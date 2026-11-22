local Utils = import './utils.libsonnet';
local clusterAPIOperator = (import '../../cluster-api-operator.libsonnet').clusterAPIOperator;

{
  clusterAPIOperator+: Utils.withAppLabel(clusterAPIOperator.app, {
    // A component responsible for the provisioning of infrastructure/computational resources
    // required by the Cluster or by Machines (e.g. VMs, networking, etc.). For example,
    // cloud Infrastructure Providers include AWS, Azure, and Google, and bare metal
    // Infrastructure Providers include VMware, MAAS, and metal3.io.
    infrastructureProvider: {
      aws: {
        apiVersion: 'operator.cluster.x-k8s.io/v1alpha2',
        kind: 'InfrastructureProvider',
        metadata: {
          name: 'aws',
          namespace: clusterAPIOperator.app,
        },
        spec: {
          version: 'v2.1.4',
          configSecret: {
            name: 'aws-credentials',
          },
        },
      },
    },
  }),
}
