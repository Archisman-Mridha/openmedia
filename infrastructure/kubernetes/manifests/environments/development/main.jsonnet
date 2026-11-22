local k8sServiceHost = 'k3d-development.openmedia-server-0';

(import 'networking/cilium.libsonnet')(k8sServiceHost) + {
  cilium+: {
    ztunnelSecret: std.parseYaml(importstr 'secrets/cilium/cilium-ztunnel-secrets.yaml'),
  },
} +

(import 'atlas-operator.libsonnet') +
(import 'cloudnative-pg.libsonnet') +
(import 'debezium-operator.libsonnet') +
(import 'strimzi.libsonnet') +
(import 'flink-operator.libsonnet') +
(import 'dragonfly-operator.libsonnet') +

(import 'openmedia.libsonnet') + {
  openmedia+: {
    secrets: {
      postgresSuperuserCredentials: std.parseYaml(importstr 'secrets/openmedia/openmedia-postgres-superuser-credentials.yaml'),
      postgresCredentials: std.parseYaml(importstr 'secrets/openmedia/openmedia-postgres-credentials.yaml'),
      kafkaCredentials: std.parseYaml(importstr 'secrets/openmedia/openmedia-kafka-credentials.yaml'),
      debeziumCredentials: std.parseYaml(importstr 'secrets/openmedia/openmedia-debezium-credentials.yaml'),
      dragonflyCredentials: std.parseYaml(importstr 'secrets/openmedia/openmedia-dragonfly-credentials.yaml'),
    },
  },
} +

{}
