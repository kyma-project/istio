OS_ARCH ?= $(shell uname | awk '{print tolower($0)}')
KYMA_DOMAIN ?= $(shell kubectl config view -o json | jq '.clusters[0].cluster.server' | sed -e "s/https:\/\/api.//" -e 's/"//g')

# Pinned to a commit SHA (not the mutable main branch) so the content is stable.
# Update HELLO_PROTO_SHA256 if HELLO_PROTO_REF changes:
#   curl -sSL https://github.com/kyma-project/networking-dev-tools/raw/<ref>/grpcbin/pkg/hello/hello.proto | shasum -a 256
HELLO_PROTO_REF := c9700cb78ad545906fae515c8b47c6ed1b0616fc
HELLO_PROTO_SHA256 := 421b9f788cbf361465d5f3eea4809f11ed89d6869c7dbadf8af5b2083286b75f

hello.proto:
	@echo "Downloading proto definition for grpcbin"
	curl -sSL https://github.com/kyma-project/networking-dev-tools/raw/$(HELLO_PROTO_REF)/grpcbin/pkg/hello/hello.proto -o hello.proto
	echo "$(HELLO_PROTO_SHA256)  hello.proto" | shasum -a 256 --check

deploy-helm:
	helm dependency update load-testing
	helm upgrade -n load-testing --wait --install load-testing load-testing --set IngressGatewayIP=$(shell kubectl -n istio-system get service istio-ingressgateway -o jsonpath='{.status.loadBalancer.ingress[0].ip}') --set Domain=${KYMA_DOMAIN} --create-namespace --wait

grpc-load-test:
	@echo "Running gRPC load test"
	KYMA_DOMAIN=${KYMA_DOMAIN} go test -v -timeout 35m -run TestPerformanceGRPC

export-results:
	@echo "Exporting results"
	kubectl cp $(shell kubectl get pods --selector=app=load-testing-sftp -n load-testing -o jsonpath='{.items[0].metadata.name}'):/tmp results -n load-testing