# Security Considerations

The Istio module supports administrative operations that, by design, carry cluster-wide impact. This document explains the risks of these operations and provides guidance on how to perform them safely.

## Feature Flags via the istio-features ConfigMap

The `istio-features` ConfigMap in the `kyma-system` namespace drives low-level installation behavior through JSON feature flags in its `features` key. For more information, see [Beta Istio Features](./00-45-istio-features-configmap.md).

### Risk

These flags change cluster-wide data-plane and control-plane behavior. Anyone with write access to the ConfigMap in `kyma-system` can alter mesh-wide networking and resource behavior without editing the Istio CR itself.

### How to Avoid Misuse

- Restrict write access to the `kyma-system` namespace, and specifically to the `istio-features` ConfigMap, to trusted operators only.
- Treat changes to these flags as a destructive operation that affect the whole mesh.

## RBAC Roles and the Edit Aggregation

The Istio module ships aggregated ClusterRoles:

- `kyma-istio-view` — read-only access to the Istio CR.
- `kyma-istio-resources-view` — read-only access to resources from all API groups managed by Istio.
- `kyma-istio-edit` — full access to the Istio CR.
- `kyma-istio-resources-edit` — full access to resources from all API groups managed by Istio.

The edit roles carry the `rbac.authorization.k8s.io/aggregate-to-edit` label and the view roles carry `aggregate-to-view`, so they aggregate into the standard Kubernetes `edit` and `view` roles. Principals who hold a cluster-wide `edit` binding therefore inherit full access to the Istio CR and managed resources, including the `delete` verb. For more information about the roles, see the [Istio module README](./README.md).

### Risk

Because `kyma-istio-edit` aggregates into `edit`, a broad `edit` grant silently includes full control of the Istio CR. Full access to the Istio CR includes the ability to delete it, which triggers uninstallation of Istio across the cluster.

### How to Avoid Misuse

- Audit who holds the aggregated `edit` and `admin` cluster roles; assume each of them can administer and uninstall the Istio module.
- Where general editors should not administer the mesh, avoid cluster-wide `edit` bindings and grant scoped roles instead.
- Reserve `kyma-istio-edit` for trusted mesh operators and prefer `kyma-istio-view` for everyone who only need read access.

## Deleting the Istio CR Triggers Uninstallation

Applying the Istio CR triggers installation of Istio and deleting it triggers uninstallation of Istio. For more information, see [Istio Custom Resource](./04-00-istio-custom-resource.md).

### Risk

Deleting the Istio CR is a destructive, cluster-wide action: it removes the service mesh and breaks mTLS, sidecar injection, and traffic policies for every workload that depends on it. Because the delete capability is carried by `kyma-istio-edit` and the aggregated `edit` role, this action is available to a wider set of principals than operators may expect.

### How to Avoid Misuse

- Restrict delete access to the Istio CR to a minimal set of operators; review the aggregated `edit` bindings described above.
- If the Istio CR is removed unintentionally, follow [Reverting the Istio module's deletion](./troubleshooting/03-50-recovering-from-unintentional-istio-removal.md).
- Treat the Istio CR as a protected resource in admission policy or GitOps guardrails where available.
