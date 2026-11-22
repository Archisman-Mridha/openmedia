local AtlasOperator = import './atlas-operator.libsonnet';
local CloudNativePG = import './cloudnative-pg.libsonnet';
local Dragonfly = import './dragonfly-operator.libsonnet';
local Meilisearch = import './meilisearch.libsonnet';
local Strimzi = import './strimzi.libsonnet';
local Utils = import './utils.libsonnet';

local app = 'openmedia';

local publishedTables = ['users', 'profiles', 'followships', 'posts'];

// NOTE : For simplicity, we are using the same database user everywhere :
//        the backend, Atlas, Debezium and Flink.

local postgresCluster = CloudNativePG.newCluster(app + '-postgres', app) + {
  cluster+: {
    spec+: {
      enableSuperuserAccess: true,
      superuserSecret: { name: app + '-postgres-superuser-credentials' },

      bootstrap: {
        initdb: {
          database: app,
          owner: app,
          secret: { name: app + '-postgres-credentials' },

          postInitSQL: [std.format('ALTER ROLE %s WITH REPLICATION', app)],

          // Thanks to the convention over configuration paradigm, you can let the operator choose
          // a default database name (app) and a default application user name (same as the
          // database name), as well as randomly generate a secure password for both the superuser
          // and the application user in Postgres.
        },
      },
    },
  },

  /*
    In PostgreSQL's publish-and-subscribe replication model, a publication is the source of data
    changes. It acts as a logical container for the change sets (also known as replication sets)
    generated from one or more tables within a database.

    According to the Postgres documentation :

      A publication can be defined on any physical replication primary. The node where a
      publication is defined is referred to as publisher. A publication is a set of changes
      generated from a table or a group of tables, and might also be described as a change set or
      replication set. Each publication exists in only one database.
  */
  publication: {
    apiVersion: 'postgresql.cnpg.io/v1',
    kind: 'Publication',
    metadata: {
      name: app,
      namespace: app,
    },
    spec: {
      cluster: {
        name: app + '-postgres',
      },
      dbname: app,
      name: app,
      target: {
        objects: [
          {
            table: {
              schema: 'public',
              name: tableName,
            },
          }
          for tableName in publishedTables
        ],
      },
    },
  },
};

local databaseSchema =
  local databaseSecretKeyRef = {
    key: 'uri',
    name: app + '-postgres-credentials',
  };

  local schema = importstr '../../../../backend/schema.sql';

  AtlasOperator.newDatabaseSchema(app, app, databaseSecretKeyRef, schema);

local kafkaCluster =
  local controllerVolumeSize = '1Gi',
        brokerVolumeSize = '5Gi';

  local topics = [
    std.format('events.%s.%s', [tableName, operation])
    for tableName in publishedTables
    if tableName != 'followships'
    for operation in ['created', 'edited', 'deleted']
  ] + ['events.followships'];

  local consumerGroups = [
    {
      local consumerGroupName = app,

      name: consumerGroupName,
      users: [
        {
          name: app,
          acls: [
            {
              resource: {
                type: 'topic',
                name: topic,
                patternType: 'literal',
              },
              operations: ['Describe', 'Read', 'Write'],
              host: '*',
            }
            for topic in topics
          ],
        },
      ],
    },
  ];

  local credentialsSecretName = app + '-kafka-credentials';

  Strimzi.newCluster(app + '-kafka', app, controllerVolumeSize, brokerVolumeSize, topics, consumerGroups) + {
    cluster+: {
      spec+: {
        kafka+: {
          listeners: [
            {
              name: 'plain',
              port: 9092,
              type: 'internal',
              tls: false,
              authentication: {
                type: 'custom',
                sasl: true,
                listenerConfig: {
                  'sasl.enabled.mechanisms': 'PLAIN',
                  'plain.sasl.jaas.config': std.format(
                    'org.apache.kafka.common.security.plain.PlainLoginModule required user_%s="${strimzisecrets:%s/%s:password}";',
                    [app, app, credentialsSecretName]
                  ),
                },
              },
            },
          ],
        },
      },
    },

    credentialsSecretReader: {
      role: {
        apiVersion: 'rbac.authorization.k8s.io/v1',
        kind: 'Role',
        metadata: {
          name: credentialsSecretName + '-reader',
          namespace: app,
        },
        rules: [{
          apiGroups: [''],
          resources: ['secrets'],
          resourceNames: [credentialsSecretName],
          verbs: ['get'],
        }],
      },

      roleBinding: {
        apiVersion: 'rbac.authorization.k8s.io/v1',
        kind: 'RoleBinding',
        metadata: {
          name: credentialsSecretName + '-reader',
          namespace: app,
        },
        roleRef: {
          apiGroup: 'rbac.authorization.k8s.io',
          kind: 'Role',
          name: credentialsSecretName + '-reader',
        },
        subjects: [{
          kind: 'ServiceAccount',
          name: app + '-kafka-kafka',
          namespace: app,
        }],
      },
    },
  };

local debeziumServer = {
  apiVersion: 'debezium.io/v1alpha1',
  kind: 'DebeziumServer',
  metadata: {
    name: app + '-debezium',
    namespace: app,
  },
  spec: {
    version: '3.7.1.Final',

    source: {
      class: 'io.debezium.connector.postgresql.PostgresConnector',

      offset: {
        file: { fileName: '/debezium/data/offsets.dat' },
      },

      config: {
        'database.hostname': app + '-postgres-rw',
        'database.port': '5432',
        'database.user': app,
        'database.password': '${POSTGRES_PASSWORD}',
        'database.dbname': app,

        /*
          Changesets are created from the WAL using the logical decoding output plugin (pgoutput in
          this case).

          The publication decides which changesets to keep.

          And the logical replication slot keeps track of which changesets have been read.
         */

        'plugin.name': 'pgoutput',

        'publication.name': app,
        'publication.autocreate.mode': 'disabled',

        // By default, when the Debezium PostgreSQL connector starts, if the configured replication
        // slot does not exist, the connector creates it automatically.
        // If you prefer more control over the replication slot setup, particularly in production
        // environments, you can create the replication slot manually before starting the connector.
        'slot.name': app,

        'skipped.operations': 't',
        'tombstones.on.delete': 'false',

        'table.include.list': std.join(',', ['public.' + tableName for tableName in publishedTables]),
        'column.exclude.list': 'public.users.password',

        // By default, the PostgreSQL connector writes change events for all INSERT, UPDATE, and
        // DELETE operations that occur in a table to a single Apache Kafka topic that is specific
        // to that table. The connector uses the following convention to name change event topics:
        // topicPrefix.schemaName.tableName.

        // Topic prefix that provides a namespace for the particular PostgreSQL database server or
        // cluster in which Debezium is capturing changes. The prefix should be unique across all
        // other connectors, since it is used as a topic name prefix for all Kafka topics that
        // receive records from this connector.
        'topic.prefix': 'events',
      },
    },

    // Connectors can be configured with transformations to make lightweight per message
    // modifications. Debezium provides several single message transformations (SMTs) that you can
    // use to either modify records before they are sent to Apache Kafka (by applying them to the
    // Debezium connectors), or when they are read from Kafka by a sink connector. Also Debezium
    // Server supports the usage of SMTs.
    transforms: [
      {
        /*
          By default, Debezium streams all of the change events that it reads from a table to a
          single static topic. However, there might be situations in which you might want to
          reroute selected events to other topics, based on the event content. The process of
          routing messages based on their content is described in the Content-based routing
          messaging pattern. To apply this pattern in Debezium, you use the content-based routing
          single message transform (SMT) to write expressions that are evaluated for each event.
          Depending how an event is evaluated, the SMT either routes the event message to the
          original destination topic, or reroutes it to the topic that you specify in the
          expression.

          For security reasons, the content-based routing SMT is not included with the Debezium
          connector archives. Instead, it is provided in a separate artifact,
          debezium-scripting-3.7.1.Final.tar.gz.

          To use the content-based routing SMT with a Debezium connector plug-in, you must
          explicitly add the SMT artifact to your Kafka Connect environment.
         */
        type: 'io.debezium.transforms.ContentBasedRouter',
        config: {
          // In addition to the change event messages that a Debezium connector emits when a
          // database change occurs, the connector also emits other types of messages, including
          // heartbeat messages, and metadata messages about schema changes and transactions.
          // Because the structure of these other messages differs from the structure of the change
          // event messages that the SMT is designed to process, it’s best to configure the
          // connector to selectively apply the SMT, so that it processes only the intended data
          // change messages.
          'topic.regex': 'events\\.public\\..*',
          /*
            The content-based routing SMT supports scripting languages that integrate with JSR 223
            (Scripting for the Java™ Platform).

            Debezium does not come with any implementations of the JSR 223 API. To use an
            expression language with Debezium, you must download the JSR 223 script engine
            implementation for the language. For example, for Groovy 3, you can download its JSR
             223 implementation from https://groovy-lang.org/.
          */
          language: 'jsr223.groovy',
          'topic.expression': '${ROUTE_TOPIC_EXPRESSION}',
        },
      },
    ],

    sink: {
      type: 'kafka',
      config: {
        // Set this to a list of host/port pairs to use for establishing the initial connection to
        // the Kafka cluster. Once a connection is established to one of these brokers, the service
        // will then discover and make use of all Kafka brokers in the cluster, regardless of which
        // servers are specified here for bootstrapping.
        // We recommend that you include more than one broker in this list, in case one of those is
        // down.
        'producer.bootstrap.servers': std.format('%s-kafka-bootstrap:9092', app + '-kafka'),

        'producer.key.serializer': 'org.apache.kafka.common.serialization.StringSerializer',
        'producer.value.serializer': 'org.apache.kafka.common.serialization.StringSerializer',

        'producer.security.protocol': 'SASL_PLAINTEXT',
        'producer.sasl.mechanism': 'PLAIN',
        'producer.sasl.jaas.config': std.format(
          'org.apache.kafka.common.security.plain.PlainLoginModule required username="%s" password="${KAFKA_PASSWORD}";',
          app
        ),
      },
    },

    format: {
      value: {
        type: 'json',
        config: { 'schemas.enable': 'false' },
      },
    },

    runtime: {
      environment: {
        from: [{
          secretRef: { name: app + '-debezium-credentials' },
        }],
        vars: [{
          name: 'ENABLE_DEBEZIUM_SCRIPTING',
          value: 'true',
        }, {
          name: 'ROUTE_TOPIC_EXPRESSION',
          value: importstr '../../../debezium/transforms/route-topic.groovy',
        }],
      },

      storage: {
        data: { type: 'persistent' },
      },

      templates: {
        volumeClaim: {
          accessModes: ['ReadWriteOnce'],
          resources: {
            requests: { storage: '1Gi' },
          },
        },
      },
    },
  },
};

local meilisearchCluster = Meilisearch.newCluster(app, app);

local dragonflyCluster = Dragonfly.newCluster(app + '-dragonfly', app);

{
  openmedia: Utils.withAppLabel(app, {
    namespace: Utils.newNamespace(app),

    database: {
      postgresCluster: postgresCluster,
      schema: databaseSchema,
    },

    kafkaCluster: kafkaCluster,

    debeziumServer: debeziumServer,

    dragonflyCluster: dragonflyCluster,

    meilisearchCluster: meilisearchCluster,

    backend: {},
  }),
}
