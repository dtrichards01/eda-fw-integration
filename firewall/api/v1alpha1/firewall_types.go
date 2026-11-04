package v1alpha1

import metav1 "k8s.io/apimachinery/pkg/apis/meta/v1"

// FirewallSpec is an external firewall endpoint. It is not a TopoNode.
// The fabric attaches to it through FirewallInterface resources. Addresses,
// tenants, and BGP are set on each Firewall Interface.
type FirewallSpec struct {
	// +kubebuilder:validation:Enum=paloalto;fortinet
	// +eda:ui:title="Vendor"
	Vendor string `json:"vendor"`
	// Always external-endpoint. Firewalls are not fabric nodes.
	// +kubebuilder:default="external-endpoint"
	// +kubebuilder:validation:Enum=external-endpoint
	// +eda:ui:title="Endpoint Type"
	EndpointType string `json:"endpointType,omitempty"`
	// +eda:ui:title="Description"
	Description string `json:"description,omitempty"`
	// Fabric in this namespace. The list shows every fabric in the namespace.
	// +eda:ui:autocomplete=`{"group":"fabrics.eda.nokia.com","version":"v1","resource":"fabrics"}`
	// +eda:ui:title="Fabric"
	Fabric string `json:"fabric,omitempty"`
	// +eda:ui:title="Management"
	Management ManagementSpec `json:"management"`
	// Enabled reads this firewall's security policy and keeps one Firewall Policy Report, named after the Firewall, up to date.
	// Disabled deletes the report and the policy it built. Policy Generation needs this Enabled.
	// +kubebuilder:default="Disabled"
	// +kubebuilder:validation:Enum=Enabled;Disabled
	// +eda:ui:title="Policy Report"
	PolicyReport string `json:"policyReport,omitempty"`
	// Needs Policy Report Enabled. Enabled builds one MicroSegmentationPolicy, fw-<name>, from the rules tagged eda-export-to-gbp that map to existing GroupTags.
	// Disabled keeps the translation as a preview in the Firewall Policy Report and removes the policy.
	// GroupTags and Association Policies are never built: they stay with the Microsegmentation App.
	// +kubebuilder:default="Disabled"
	// +kubebuilder:validation:Enum=Enabled;Disabled
	// +eda:ui:title="Policy Generation"
	PolicyGeneration string `json:"policyGeneration,omitempty"`
	// The vsys (Palo Alto) or VDOM (FortiGate) whose security policy is read. Empty reads vsys1 or root.
	// +kubebuilder:validation:Pattern=`^[A-Za-z0-9_-]{1,31}$`
	// +eda:ui:title="Policy Scope"
	PolicyScope string `json:"policyScope,omitempty"`
}

// ManagementSpec is how the collector reaches the firewall API.
// The password lives in a Secret named by secretRef, keys username and password.
type ManagementSpec struct {
	// HTTPS URL of the firewall UI or API, including port.
	// +eda:ui:title="URL"
	URL string `json:"url"`
	// +eda:ui:title="Credential Secret"
	SecretRef string `json:"secretRef,omitempty"`
	// Lab firewalls present a private certificate.
	// +eda:ui:title="Skip TLS Verify"
	InsecureSkipVerify bool `json:"insecureSkipVerify,omitempty"`
}

// FirewallStatus is health and the networking rollup for one external endpoint.
type FirewallStatus struct {
	// +eda:ui:title="Endpoint Type"
	EndpointType string `json:"endpointType,omitempty"`
	// Up when every NIC is up. A NIC with BGP is Up only when that session is established.
	// +eda:ui:title="Operational State"
	// +eda:ui:render=`[{"condition":"field===\"Up\"","color":"kpi_success","icon":"ArrowUpCircle","text":"Up"},{"condition":"field===\"Degraded\"","color":"kpi_major","icon":"AlarmCircle","text":"Degraded"},{"condition":"field===\"Down\"","color":"kpi_critical","icon":"ArrowDownCircle","text":"Down"},{"condition":"field===\"Unknown\"","color":"kpi_warning","icon":"RemoveCircle","text":"Unknown"}]`
	OperationalState string `json:"operationalState,omitempty"`
	// +eda:ui:title="Health"
	Health int `json:"health,omitempty"`
	// Why health is below 100: each interface that is not up and its cause,
	// or the API error. Empty when health is 100.
	// +eda:ui:title="Health Reason"
	HealthReason string `json:"healthReason,omitempty"`
	// +eda:ui:title="Reachable"
	Reachable bool `json:"reachable,omitempty"`
	// +eda:ui:title="Vendor"
	Vendor string `json:"vendor,omitempty"`
	// +eda:ui:title="Version"
	Version string `json:"version,omitempty"`
	// +eda:ui:title="Serial"
	Serial string `json:"serial,omitempty"`
	// +eda:ui:title="Model"
	Model string `json:"model,omitempty"`
	// licensed, not-required, unknown, or the vendor license state.
	// +eda:ui:title="License"
	License string `json:"license,omitempty"`
	// +eda:ui:title="Last Checked"
	LastChecked string `json:"lastChecked,omitempty"`
	// +eda:ui:title="Message"
	Message string `json:"message,omitempty"`
	// poll. These firewalls do not stream gNMI. Each poll writes this status,
	// and that write is the change EDA shows.
	// +eda:ui:title="Collection"
	Collection string `json:"collection,omitempty"`
	// +eda:ui:title="Interfaces"
	InterfaceCount int `json:"interfaceCount,omitempty"`
	// Virtual systems on Palo Alto or VDOMs on FortiGate, read on the last poll.
	// +eda:ui:title="Tenants"
	Tenants []string `json:"tenants,omitempty"`
	// +eda:ui:title="Networking"
	Networking []NetworkingStatus `json:"networking,omitempty"`
	// BGP sessions read from the firewall on the last poll.
	// +eda:ui:title="BGP"
	BGP []BGPSessionStatus `json:"bgp,omitempty"`
	// Recent vendor events from the last poll.
	// +eda:ui:title="Events"
	Events []EventStatus `json:"events,omitempty"`
}

// BGPSessionStatus is one BGP session reported by the firewall API.
type BGPSessionStatus struct {
	// +eda:ui:title="Neighbor"
	Neighbor string `json:"neighbor,omitempty"`
	// +eda:ui:title="State"
	State string `json:"state,omitempty"`
	// +eda:ui:title="Mode"
	Mode string `json:"mode,omitempty"`
}

// EventStatus is one vendor event from the last poll.
type EventStatus struct {
	// +eda:ui:title="Time"
	Time string `json:"time,omitempty"`
	// +eda:ui:title="Severity"
	Severity string `json:"severity,omitempty"`
	// +eda:ui:title="Message"
	Message string `json:"message,omitempty"`
}

// +kubebuilder:object:root=true
// +kubebuilder:subresource:status
// +kubebuilder:resource:scope=Namespaced
// +eda:ui:title="Firewall"
// +eda:ui:defaultcolumns=".spec.vendor,.spec.endpointType,.status.operationalState,.status.health,.spec.management.url"
// +kubebuilder:printcolumn:name="Vendor",type=string,JSONPath=`.spec.vendor`
// +kubebuilder:printcolumn:name="Endpoint",type=string,JSONPath=`.spec.endpointType`
// +kubebuilder:printcolumn:name="State",type=string,JSONPath=`.status.operationalState`
// +kubebuilder:printcolumn:name="Health",type=integer,JSONPath=`.status.health`
// +kubebuilder:printcolumn:name="Health Reason",type=string,JSONPath=`.status.healthReason`
// +kubebuilder:printcolumn:name="Version",type=string,JSONPath=`.status.version`
// +kubebuilder:printcolumn:name="Management",type=string,JSONPath=`.spec.management.url`
type Firewall struct {
	metav1.TypeMeta   `json:",inline"`
	metav1.ObjectMeta `json:"metadata,omitempty"`
	Spec              FirewallSpec   `json:"spec,omitempty"`
	Status            FirewallStatus `json:"status,omitempty"`
}

// +kubebuilder:object:root=true
type FirewallList struct {
	metav1.TypeMeta `json:",inline"`
	metav1.ListMeta `json:"metadata,omitempty"`
	Items           []Firewall `json:"items"`
}

func init() {
	SchemeBuilder.Register(&Firewall{}, &FirewallList{})
}

// NetworkingStatus is one firewall NIC as seen from this endpoint.
type NetworkingStatus struct {
	Name            string `json:"name"`
	Side            string `json:"side,omitempty"`
	Address         string `json:"address,omitempty"`
	ObservedAddress string `json:"observedAddress,omitempty"`
	Zone            string `json:"zone,omitempty"`
	// Same icon as the firewall list. Includes BGP when the NIC specifies it.
	// +eda:ui:title="Operational State"
	// +eda:ui:render=`[{"condition":"field===\"Up\"","color":"kpi_success","icon":"ArrowUpCircle","text":"Up"},{"condition":"field===\"Degraded\"","color":"kpi_major","icon":"AlarmCircle","text":"Degraded"},{"condition":"field===\"Down\"","color":"kpi_critical","icon":"ArrowDownCircle","text":"Down"},{"condition":"field===\"Unknown\"","color":"kpi_warning","icon":"RemoveCircle","text":"Unknown"}]`
	OperationalState string `json:"operationalState,omitempty"`
	Node             string `json:"node,omitempty"`
	Interface        string `json:"interface,omitempty"`
	VirtualNetwork   string `json:"virtualNetwork,omitempty"`
	Attachment       string `json:"attachment,omitempty"`
}
