package cluster

import (
	"context"

	"github.com/samber/oops"
	"k8s.io/client-go/tools/clientcmd"
	"sigs.k8s.io/controller-runtime/pkg/client"
)

// Represents a Kubernetes cluster.
type Cluster struct {
	// Context of this cluster in the ClusterMan owned kubeconfig file.
	kubeconfigContext string

	// Client to the Kubernetes cluster.
	client client.Client
}

func New(kubeconfigContext string) *Cluster {
	return &Cluster{
		kubeconfigContext: kubeconfigContext,
	}
}

// Returns the client to the Kubernetes cluster.
func (c *Cluster) Client(ctx context.Context) (client.Client, error) {
	if c.client != nil {
		return c.client, nil
	}

	// Load the cluster's kubeconfig.
	clientConfig, err := clientcmd.NewNonInteractiveDeferredLoadingClientConfig(
		clientcmd.NewDefaultClientConfigLoadingRules(),
		&clientcmd.ConfigOverrides{CurrentContext: c.kubeconfigContext},
	).ClientConfig()
	if err != nil {
		return nil, oops.Wrapf(err, "Failed loading kubeconfig")
	}

	client, err := client.New(clientConfig, client.Options{})
	if err != nil {
		return nil, oops.Wrapf(err, "Failed creating Kubernetes client")
	}

	c.client = client

	return client, nil
}
