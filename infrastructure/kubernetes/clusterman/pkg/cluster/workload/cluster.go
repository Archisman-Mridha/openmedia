package workload

import (
	"context"

	"openmedia.io/clusterman/pkg/cluster"
	"sigs.k8s.io/controller-runtime/pkg/client"
)

const AppNameClusterAPIOperator = "cluster-api-operator"

// Represents a Cluster API managed Kubernetes cluster.
type Cluster struct {
	cluster.Cluster
}

func New(ctx context.Context,
	renderredManifestsDir string,
	managementClusterClient client.Client,
) (*Cluster, error) {
	// Ensure that the Cluster API Operator is installed in the management cluster.

	// TODO : Implement.

	return nil, nil
}
