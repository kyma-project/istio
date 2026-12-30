package resources

import (
	"context"
	"testing"

	"github.com/go-logr/logr"
	. "github.com/onsi/ginkgo/v2"
	. "github.com/onsi/gomega"
	networkingv1alpha3 "istio.io/client-go/pkg/apis/networking/v1alpha3"
	securityv1 "istio.io/client-go/pkg/apis/security/v1"
	metav1 "k8s.io/apimachinery/pkg/apis/meta/v1"
	"k8s.io/apimachinery/pkg/runtime"
	"k8s.io/apimachinery/pkg/runtime/schema"
	"sigs.k8s.io/controller-runtime/pkg/client"
	"sigs.k8s.io/controller-runtime/pkg/client/fake"
)

var sc *runtime.Scheme

var _ = Describe("Resources", func() {
	sc = runtime.NewScheme()
	Expect(networkingv1alpha3.AddToScheme(sc)).To(Succeed())

	DescribeTable("FindUserCreatedIstioResourcesDescribe", func(ctx context.Context, logger logr.Logger, client client.Client, configuration resourceFinderConfiguration, want []Resource, wantErr bool) {
		i := &IstioResourcesFinder{
			ctx:           ctx,
			logger:        logger,
			client:        client,
			configuration: configuration,
		}
		got, err := i.FindUserCreatedIstioResources()
		Expect(err != nil).To(Equal(wantErr))
		Expect(got).To(BeEquivalentTo(want))
	},
		Entry("should get nothing if there are only default istio resources present", context.Background(),
			logr.Discard(),
			fake.NewClientBuilder().WithScheme(sc).WithObjects(&networkingv1alpha3.EnvoyFilter{
				ObjectMeta: metav1.ObjectMeta{
					Namespace: "istio-system",
					Name:      "stats-filter-1.16",
				},
			}).Build(),
			resourceFinderConfiguration{Resources: []ResourceConfiguration{
				{
					GroupVersionKind: schema.GroupVersionKind{
						Group:   "networking.istio.io",
						Version: "v1alpha3",
						Kind:    "EnvoyFilter",
					},
					ControlledList: []ResourceMeta{
						{
							Name:      "stats-filter-1.16",
							Namespace: "istio-system",
						},
					},
				},
			},
			},
			nil,
			false,
		), Entry("should get resource if there is a customer resource present", context.Background(),
			logr.Discard(),
			fake.NewClientBuilder().WithScheme(sc).WithObjects(&networkingv1alpha3.EnvoyFilter{
				ObjectMeta: metav1.ObjectMeta{
					Namespace: "istio-system",
					Name:      "stats-filter-1.16",
				},
			}, &networkingv1alpha3.EnvoyFilter{
				ObjectMeta: metav1.ObjectMeta{
					Namespace: "other-system",
					Name:      "route-to-something",
				},
			}).Build(),
			resourceFinderConfiguration{Resources: []ResourceConfiguration{
				{
					GroupVersionKind: schema.GroupVersionKind{
						Group:   "networking.istio.io",
						Version: "v1alpha3",
						Kind:    "EnvoyFilter",
					},
					ControlledList: []ResourceMeta{
						{
							Name:      "stats-filter-1.16",
							Namespace: "istio-system",
						},
					},
				},
			},
			},
			[]Resource{
				{
					ResourceMeta: ResourceMeta{
						Namespace: "other-system",
						Name:      "route-to-something",
					}, GVK: schema.GroupVersionKind{
						Group:   "networking.istio.io",
						Version: "v1alpha3",
						Kind:    "EnvoyFilter",
					},
				},
			},
			false,
		))
})

var _ = Describe("IstioResourcesFinder", func() {
	It("should succeed when reading controlled resources list configuration", func() {
		_, err := NewIstioResourcesFinder(context.Background(), nil, logr.Logger{})
		Expect(err).ToNot(HaveOccurred())
	})
})

var _ = DescribeTable("contains", func(a []ResourceMeta, b Resource, should bool) {
	Expect(contains(a, b.ResourceMeta)).To(Equal(should))
},
	Entry("should return true if the array contains the resource", []ResourceMeta{{Name: "test", Namespace: "test-ns"}},
		Resource{ResourceMeta: ResourceMeta{
			Name:      "test",
			Namespace: "test-ns",
		}}, true),
	Entry("should return false if the array doesn't contain the resource", []ResourceMeta{{Name: "test", Namespace: "test-ns"}},
		Resource{ResourceMeta: ResourceMeta{
			Name:      "test",
			Namespace: "test",
		}}, false),
	Entry("should return true if the name and namespace match the pattern exactly", []ResourceMeta{{Name: "default", Namespace: "istio-system"}},
		Resource{ResourceMeta: ResourceMeta{
			Name:      "default",
			Namespace: "istio-system",
		}}, true),
	Entry("should return true if the name matches a regex pattern exactly", []ResourceMeta{{Name: `stats-filter-\d\.\d\d`, Namespace: "istio-system"}},
		Resource{ResourceMeta: ResourceMeta{
			Name:      "stats-filter-1.25",
			Namespace: "istio-system",
		}}, true),
	Entry("should return false if the namespace only contains the pattern", []ResourceMeta{{Name: "default", Namespace: "istio-system"}},
		Resource{ResourceMeta: ResourceMeta{
			Name:      "default",
			Namespace: "team-istio-system",
		}}, false),
	Entry("should return false if the name only contains the pattern", []ResourceMeta{{Name: "default", Namespace: "istio-system"}},
		Resource{ResourceMeta: ResourceMeta{
			Name:      "my-default-policy",
			Namespace: "istio-system",
		}}, false),
	Entry("should return false if both name and namespace only contain the pattern", []ResourceMeta{{Name: "default", Namespace: "istio-system"}},
		Resource{ResourceMeta: ResourceMeta{
			Name:      "my-default-policy",
			Namespace: "team-istio-system",
		}}, false),
	Entry("should return false if the name only contains a regex pattern", []ResourceMeta{{Name: `stats-filter-\d\.\d\d`, Namespace: "istio-system"}},
		Resource{ResourceMeta: ResourceMeta{
			Name:      "my-stats-filter-1.25-custom",
			Namespace: "istio-system",
		}}, false))

var _ = DescribeTable("FindUserCreatedIstioResources with the embedded controlled resources list",
	func(ctx context.Context, namespace, name string, wantBlocking bool) {
		scheme := runtime.NewScheme()
		Expect(securityv1.AddToScheme(scheme)).To(Succeed())

		k8sClient := fake.NewClientBuilder().WithScheme(scheme).WithObjects(&securityv1.PeerAuthentication{
			ObjectMeta: metav1.ObjectMeta{Namespace: namespace, Name: name},
		}).Build()

		finder, err := NewIstioResourcesFinder(ctx, k8sClient, logr.Discard())
		Expect(err).ToNot(HaveOccurred())

		got, err := finder.FindUserCreatedIstioResources()
		Expect(err).ToNot(HaveOccurred())

		if wantBlocking {
			Expect(got).To(HaveLen(1))
			Expect(got[0].ResourceMeta).To(Equal(ResourceMeta{Namespace: namespace, Name: name}))
		} else {
			Expect(got).To(BeEmpty())
		}
	},
	Entry("should not block for the PeerAuthentication owned by the module", context.Background(), "istio-system", "default", false),
	Entry("should block for a PeerAuthentication with the controlled name in a user namespace", context.Background(), "team-a", "default", true),
	Entry("should block for a PeerAuthentication with the controlled name in a namespace that only contains istio-system", context.Background(), "team-istio-system", "default", true),
	Entry("should block for a PeerAuthentication in istio-system with a name that only contains the controlled name", context.Background(), "istio-system", "my-default-policy", true),
	Entry("should block for a PeerAuthentication with lookalike name and namespace", context.Background(), "team-istio-system", "my-default-policy", true))

func Test_contains(t *testing.T) {
	type args struct {
		s []ResourceMeta
		e Resource
	}
	tests := []struct {
		name    string
		args    args
		want    bool
		wantErr bool
	}{
		{
			name: "basic",
			args: args{
				s: []ResourceMeta{
					{Name: "test", Namespace: "test-ns"},
				},
				e: Resource{ResourceMeta: ResourceMeta{
					Name:      "test",
					Namespace: "test-ns",
				}},
			},
			want:    true,
			wantErr: false,
		},
	}
	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			got, err := contains(tt.args.s, tt.args.e.ResourceMeta)
			if got != tt.want {
				t.Errorf("contains() = %v, want %v", got, tt.want)
			}
			if err != nil != tt.wantErr {
				t.Errorf("error happened = %v, wanted %v", err != nil, tt.wantErr)
			}
		})
	}
}
