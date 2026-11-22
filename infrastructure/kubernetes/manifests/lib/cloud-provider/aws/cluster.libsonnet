local Utils = import './utils.libsonnet';

local app = 'cluster';

function(name, region, sshKeyName) {
  cluster: Utils.withAppLabel(app, {
    namespace: Utils.newNamespace(app),

    cluster: {
      apiVersion: 'cluster.x-k8s.io/v1beta1',
      kind: 'Cluster',
      metadata: {
        name: name,
        namespace: app,
      },
      spec: {
        clusterNetwork: {
          pods: {
            cidrBlocks: [
              '192.168.0.0/16',
            ],
          },
        },
        controlPlaneRef: {
          apiVersion: 'controlplane.cluster.x-k8s.io/v1beta1',
          kind: 'KubeadmControlPlane',
          name: name,
        },
        infrastructureRef: {
          apiVersion: 'infrastructure.cluster.x-k8s.io/v1beta2',
          kind: 'AWSCluster',
          name: name,
        },
      },
    },

    awsCluster: {
      apiVersion: 'infrastructure.cluster.x-k8s.io/v1beta2',
      kind: 'AWSCluster',
      metadata: {
        name: name,
        namespace: app,
      },
      spec: {
        controlPlaneLoadBalancer: {
          loadBalancerType: 'nlb',
          healthCheckProtocol: 'HTTPS',
        },
        region: region,
        sshKeyName: sshKeyName,
      },
    },

    controlPlane: {
      kubeadmControlPlane: {
        apiVersion: 'controlplane.cluster.x-k8s.io/v1beta1',
        kind: 'KubeadmControlPlane',
        metadata: {
          name: name,
          namespace: app,
        },
        spec: {
          kubeadmConfigSpec: {
            clusterConfiguration: {
              controllerManager: {
                extraArgs: {
                  'cloud-provider': 'external',
                },
              },
            },
            initConfiguration: {
              nodeRegistration: {
                kubeletExtraArgs: {
                  'cloud-provider': 'external',
                },
                name: '{{ ds.meta_data.local_hostname }}',
              },
            },
            joinConfiguration: {
              nodeRegistration: {
                kubeletExtraArgs: {
                  'cloud-provider': 'external',
                },
                name: '{{ ds.meta_data.local_hostname }}',
              },
            },
          },
          machineTemplate: {
            infrastructureRef: {
              apiVersion: 'infrastructure.cluster.x-k8s.io/v1beta2',
              kind: 'AWSMachineTemplate',
              name: std.format('%s-control-plane', [name]),
            },
          },
          replicas: 3,
          version: '1.37.1',
        },
      },

      awsMachineTemplate: {
        apiVersion: 'infrastructure.cluster.x-k8s.io/v1beta2',
        kind: 'AWSMachineTemplate',
        metadata: {
          name: std.format('%s-control-plane', [name]),
          namespace: app,
        },
        spec: {
          template: {
            spec: {
              iamInstanceProfile: 'control-plane.cluster-api-provider-aws.sigs.k8s.io',
              instanceType: 't4g.medium',
              sshKeyName: sshKeyName,
            },
          },
        },
      },
    },
  }),
}
