local Tanka = import 'github.com/grafana/jsonnet-libs/tanka-util/main.libsonnet',
      Helm = Tanka.helm.new(std.thisFile);
local Utils = import './utils.libsonnet';

local app = 'flink-kubernetes-operator';

{
  flinkOperator: Utils.withAppLabel(app, {
    namespace: Utils.newNamespace(app),

    operator: Utils.withNamespace(app, Helm.template(app, Utils.chartsDir(app, std.thisFile), {
      version: '1.16.1',

      namespace: app,
      createNamespace: false,

      values: {
        webhook: { create: false },
      },
    })),
  }),
}
