package v1alpha1

import metav1 "k8s.io/apimachinery/pkg/apis/meta/v1"

// FirewallInterfaceSpec is one NIC on an external firewall.
// Classic: Attachment is the leaf edge port in a virtual network you build
// first, and BGP is the eBGP neighbor on that network. Advanced Networking:
// the NIC is a FortiGate underlay port to a spine, and the app builds the
// spine default interface, default BGP group and peer, and policy. Set
// Attachment and BGP, or Advanced Networking, not both.
type FirewallInterfaceSpec struct {
	// Firewall in this namespace. Vendor on that Firewall selects the API.
	// +eda:ui:autocomplete=`{"group":"firewall.eda.labs","version":"v1alpha1","resource":"firewalls"}`
	// +eda:ui:title="Firewall"
	Firewall string `json:"firewall"`
	// Device interface name: ethernet1/1 on Palo Alto, port2 on FortiGate.
	// +eda:ui:title="Interface"
	Name string `json:"name"`
	// +kubebuilder:validation:Enum=inside;outside
	// +eda:ui:title="Side"
	Side string `json:"side"`
	// IPv4 address and prefix, for example 10.31.1.1/24. The fabric gateway
	// is .254 in this subnet, or .253 when the firewall is .254.
	// +eda:ui:title="Address"
	Address string `json:"address"`
	// VLAN tag pushed to this firewall NIC. Empty leaves the port untagged.
	// Palo Alto creates a subinterface. FortiGate creates a VLAN interface on this port.
	// +kubebuilder:validation:Minimum=1
	// +kubebuilder:validation:Maximum=4094
	// +eda:ui:title="VLAN"
	VlanID int32 `json:"vlanID,omitempty"`
	// +eda:ui:title="Zone"
	Zone string `json:"zone,omitempty"`
	// Allow ping on this NIC. Off unless set. Palo Alto attaches management
	// profile eda-ping. FortiGate adds ping to the interface allowaccess.
	// When off, ping is removed and the NIC does not answer ping.
	// +eda:ui:title="Allow Ping"
	AllowPing bool `json:"allowPing,omitempty"`
	// Palo Alto virtual system or FortiGate VDOM for this NIC. Empty uses
	// vsys1 or root. Status on the Firewall lists the tenants it has.
	// +eda:ui:title="Tenant"
	Tenant string `json:"tenant,omitempty"`
	// +kubebuilder:default=true
	// +eda:ui:title="Enabled"
	Enabled *bool `json:"enabled,omitempty"`
	// On: the collector writes this NIC, its BGP neighbor, and any Advanced
	// Networking services through the firewall API, and removes them when
	// this interface is deleted. Off: observe only. The collector reports
	// port and BGP state and writes nothing to the firewall.
	// +eda:ui:title="Configure Firewall"
	ConfigureFirewall bool `json:"configureFirewall,omitempty"`
	// Classic interconnect. Create the virtual network first: it owns the
	// leaf edge port, router, IRB or routed interface, and fabric BGP peer,
	// and this app creates none of them. Hidden while Advanced Networking
	// is set.
	// +eda:ui:title="Attachment"
	// +eda:ui:visibleif=`!isSet("spec.advanced")`
	Attachment *AttachmentSpec `json:"attachment,omitempty"`
	// Classic eBGP neighbor written to the firewall in the selected tenant.
	// The fabric side of the session is the BGP peer in the virtual network,
	// which has to exist already. Hidden while Advanced Networking is set.
	// +eda:ui:title="BGP"
	// +eda:ui:visibleif=`!isSet("spec.advanced")`
	BGP *InterfaceBGPSpec `json:"bgp,omitempty"`
	// Default route in this interface's virtual network towards the firewall.
	// Inside classic interfaces only. Hidden while Advanced Networking is set.
	// +eda:ui:title="Default Route"
	// +eda:ui:visibleif=`!isSet("spec.advanced")`
	DefaultRoute *DefaultRouteSpec `json:"defaultRoute,omitempty"`
	// FortiGate underlay to a spine. The app creates the spine default
	// interface, EVPN policy, default BGP group, and default BGP peer, and
	// pushes the VXLAN services to the FortiGate. No virtual network is
	// needed for the underlay. Hidden while Attachment or BGP is set.
	// +eda:ui:title="Advanced Networking"
	// +eda:ui:visibleif=`!isSet("spec.attachment") && !isSet("spec.bgp")`
	// +eda:ui:condition=`{"condition":"!isSet(\"spec.advanced\") || (!isSet(\"spec.attachment\") && !isSet(\"spec.bgp\"))", "errorMsg":"Advanced Networking creates its own interface and BGP. Clear Attachment and BGP, or clear Advanced Networking."}`
	Advanced *AdvancedNetworkingSpec `json:"advanced,omitempty"`
}

// InterfaceBGPSpec is the classic eBGP session for one NIC.
// localAS is the fabric AS. peerAS is the firewall AS.
type InterfaceBGPSpec struct {
	// +kubebuilder:default=ebgp
	// +kubebuilder:validation:Enum=ebgp
	// +eda:ui:title="Mode"
	Mode string `json:"mode,omitempty"`
	// Fabric AS. The firewall writes this as the peer AS.
	// +eda:ui:title="Fabric AS"
	LocalAS int32 `json:"localAS"`
	// Firewall AS. The firewall writes this as its local AS.
	// +eda:ui:title="Firewall AS"
	PeerAS int32 `json:"peerAS"`
	// Fabric address the firewall peers with. Empty is the other host on a
	// /30 or /31, and .254 in larger subnets.
	// +kubebuilder:validation:Pattern=`^([0-9]{1,3}\.){3}[0-9]{1,3}$`
	// +eda:ui:title="Fabric Peer IP"
	PeerIP string `json:"peerIP,omitempty"`
}

// DefaultRouteSpec sends traffic with no more specific route in the virtual
// network to the firewall.
type DefaultRouteSpec struct {
	// None adds no default route.
	// FabricStatic: EDA adds 0.0.0.0/0 in the virtual network's router on the attachment leaf, next hop this firewall address.
	// FirewallBGP: the firewall advertises 0.0.0.0/0 to this interface's fabric BGP peer only. It needs Configure Firewall,
	// BGP, and a firewall routing context without management: a Palo Alto virtual router, or a FortiGate VDOM that is not
	// the management VDOM. Otherwise the interface shows Blocked and nothing is written.
	// +kubebuilder:default="None"
	// +kubebuilder:validation:Enum=None;FabricStatic;FirewallBGP
	// +eda:ui:title="Mode"
	Mode string `json:"mode,omitempty"`
	// FabricStatic: BFD to the firewall, so the leaf removes the route when the firewall stops answering.
	// The firewall must run BFD on this interface.
	// +eda:ui:title="BFD"
	// +eda:ui:visibleif=`self.mode === "FabricStatic"`
	BFD bool `json:"bfd,omitempty"`
	// FirewallBGP: next hop of the static default route eda-default the app writes on the firewall, usually the
	// outside fabric gateway. Empty writes no static route: the firewall's own static default is advertised.
	// +kubebuilder:validation:Pattern=`^([0-9]{1,3}\.){3}[0-9]{1,3}$`
	// +eda:ui:title="Firewall Next Hop"
	// +eda:ui:visibleif=`self.mode === "FirewallBGP"`
	FirewallNextHop string `json:"firewallNextHop,omitempty"`
}

// AdvancedNetworkingSpec is the FortiGate underlay to one spine port and
// the EVPN services carried over it.
type AdvancedNetworkingSpec struct {
	// +kubebuilder:default=evpn-vxlan
	// +kubebuilder:validation:Enum=evpn-vxlan
	// +eda:ui:title="Underlay"
	Underlay string `json:"underlay,omitempty"`
	// Spine this NIC is cabled to.
	// +eda:ui:autocomplete=`{"group":"core.eda.nokia.com","version":"v1","resource":"toponodes"}`
	// +eda:ui:title="Node"
	Node string `json:"node"`
	// Interface on the selected spine. Shown after the node is chosen.
	// +eda:ui:autocomplete=`{"type":"eql","condition":"${node}","eql":".namespace.node{.name==\"${node}\"}.srl.interface.name"}`
	// +eda:ui:title="Interface"
	Interface string `json:"interface"`
	// Default router on the spine that the underlay interface and BGP peer
	// join. Empty uses the node name. A Fabric builds router-<node>.
	// +eda:ui:autocomplete=`{"group":"routing.eda.nokia.com","version":"v1","resource":"defaultrouters"}`
	// +eda:ui:title="Default Router"
	DefaultRouter string `json:"defaultRouter,omitempty"`
	// Null is untagged. dot1q puts the spine default interface on a VLAN.
	// +kubebuilder:default="Null"
	// +kubebuilder:validation:Enum=Null;dot1q
	// +eda:ui:title="Encapsulation"
	EncapType string `json:"encapType,omitempty"`
	// Required when encapsulation is dot1q.
	// +kubebuilder:validation:Minimum=1
	// +kubebuilder:validation:Maximum=4094
	// +eda:ui:title="VLAN"
	VlanID int32 `json:"vlanID,omitempty"`
	// eBGP between the spine and the FortiGate.
	// +eda:ui:title="BGP"
	BGP AdvancedBGPSpec `json:"bgp"`
	// Loopback /32 the FortiGate sources VXLAN from and advertises in BGP.
	// Empty sources VXLAN from this port, which drops tunnels the fabric
	// sends to the FortiGate over another port.
	// +kubebuilder:validation:Pattern=`^([0-9]{1,3}\.){3}[0-9]{1,3}/32$`
	// +eda:ui:title="VTEP Address"
	VTEPAddress string `json:"vtepAddress,omitempty"`
	// Client services carried over this underlay as VXLAN. Each service is
	// one bridge domain mapped to one FortiGate VXLAN interface.
	// +eda:ui:title="Services"
	Services []AdvancedServiceSpec `json:"services,omitempty"`
}

// AdvancedBGPSpec is the spine eBGP session and its address families.
type AdvancedBGPSpec struct {
	// Spine AS. The FortiGate writes this as the remote AS.
	// +eda:ui:title="Fabric AS"
	LocalAS int32 `json:"localAS"`
	// FortiGate AS.
	// +eda:ui:title="Firewall AS"
	PeerAS int32 `json:"peerAS"`
	// ipv4-unicast carries the VTEP address. evpn carries the services.
	// +kubebuilder:default={"ipv4-unicast","evpn"}
	// +eda:ui:title="Address Families"
	Families []string `json:"families,omitempty"`
}

// AdvancedServiceSpec maps one client virtual network to the FortiGate.
type AdvancedServiceSpec struct {
	// FortiGate VDOM for this service. Empty uses root. This lab FortiGate
	// has only root, so the service is in the same VDOM as this NIC.
	// +eda:ui:title="Tenant"
	Tenant string `json:"tenant,omitempty"`
	// Client virtual network. Its bridge domain supplies the VNI, EVI, and
	// route target pushed to the FortiGate.
	// +eda:ui:autocomplete=`{"group":"services.eda.nokia.com","version":"v2","resource":"virtualnetworks"}`
	// +eda:ui:title="Virtual Network"
	VirtualNetwork string `json:"virtualNetwork"`
	// Bridge domain in that virtual network. Empty uses its only bridge domain.
	// +eda:ui:title="Bridge Domain"
	BridgeDomain string `json:"bridgeDomain,omitempty"`
	// Expected VNI. Empty reads it from the bridge domain. When set, it has
	// to match the bridge domain.
	// +eda:ui:title="VNI"
	VNI int32 `json:"vni,omitempty"`
	// FortiGate address on this service, for example 10.208.0.1/24.
	// +eda:ui:title="Address"
	Address string `json:"address"`
	// Allow ping on the service VXLAN interface.
	// +eda:ui:title="Allow Ping"
	AllowPing bool `json:"allowPing,omitempty"`
}

// AttachmentSpec selects the leaf edge port for a classic firewall NIC.
type AttachmentSpec struct {
	// Node this cable attaches to. The list is the nodes in the namespace.
	// +eda:ui:autocomplete=`{"group":"core.eda.nokia.com","version":"v1","resource":"toponodes"}`
	// +eda:ui:title="Node"
	Node string `json:"node"`
	// Interface on the selected node. Shown after the node is chosen.
	// A slash from the node, such as ethernet-1/4, is stored as ethernet-1-4.
	// +eda:ui:autocomplete=`{"type":"eql","condition":"${node}","eql":".namespace.node{.name==\"${node}\"}.srl.interface.name"}`
	// +eda:ui:title="Interface"
	Interface string `json:"interface"`
	// Existing virtual network in this namespace. The list shows the virtual
	// networks that already exist. This app does not create one.
	// +eda:ui:autocomplete=`{"group":"services.eda.nokia.com","version":"v2","resource":"virtualnetworks"}`
	// +eda:ui:title="Virtual Network"
	VirtualNetwork string `json:"virtualNetwork"`
	// Null is untagged. dot1q is a VLAN to the leaf. VXLAN belongs in Advanced Networking.
	// +kubebuilder:default="Null"
	// +kubebuilder:validation:Enum=Null;dot1q
	// +eda:ui:title="Encapsulation"
	EncapType string `json:"encapType,omitempty"`
	// Required when encapsulation is dot1q.
	// +eda:ui:title="VLAN"
	VlanID int32 `json:"vlanID,omitempty"`
}

// FirewallInterfaceStatus is the observed NIC and its fabric attachment.
type FirewallInterfaceStatus struct {
	// Up when the port is up. When this interface has BGP, Up also requires that session to be established.
	// +eda:ui:title="Operational State"
	// +eda:ui:render=`[{"condition":"field===\"Up\"","color":"kpi_success","icon":"ArrowUpCircle","text":"Up"},{"condition":"field===\"Degraded\"","color":"kpi_major","icon":"AlarmCircle","text":"Degraded"},{"condition":"field===\"Down\"","color":"kpi_critical","icon":"ArrowDownCircle","text":"Down"},{"condition":"field===\"Unknown\"","color":"kpi_warning","icon":"RemoveCircle","text":"Unknown"}]`
	OperationalState string `json:"operationalState,omitempty"`
	// +eda:ui:title="Observed Address"
	ObservedAddress string `json:"observedAddress,omitempty"`
	// +eda:ui:title="Zone"
	Zone string `json:"zone,omitempty"`
	// +eda:ui:title="Admin State"
	AdminState string `json:"adminState,omitempty"`
	// Leaf Interface resource created for this attachment.
	// +eda:ui:title="Attachment"
	AttachmentName string `json:"attachmentName,omitempty"`
	// +eda:ui:title="Virtual Network"
	VirtualNetwork string `json:"virtualNetwork,omitempty"`
	// Advanced Networking services as resolved from the bridge domain.
	// +eda:ui:title="Services"
	Services []ServiceStatus `json:"services,omitempty"`
	// +eda:ui:title="Message"
	Message string `json:"message,omitempty"`
	// Whether the firewall runs this spec, read back through the vendor API. Applied means the running
	// config has it; Verified also needs the interface Up. Pending and Committing say what is missing.
	// +eda:ui:title="Config State"
	ConfigState string `json:"configState,omitempty"`
	// +eda:ui:title="Config Detail"
	ConfigDetail string `json:"configDetail,omitempty"`
	// metadata.generation the config state was computed for.
	// +eda:ui:title="Observed Generation"
	ObservedGeneration int64 `json:"observedGeneration,omitempty"`
	// Last Palo Alto commit job the collector enqueued.
	// +eda:ui:title="Commit Job"
	CommitJob string `json:"commitJob,omitempty"`
	// +eda:ui:title="Applied At"
	AppliedAt string `json:"appliedAt,omitempty"`
	// When this generation started waiting for the firewall.
	// +eda:ui:title="Pending Since"
	PendingSince string `json:"pendingSince,omitempty"`
	// The Default Route outcome. Configured: the fabric static route is requested. Advertised: the firewall
	// sends 0.0.0.0/0 to this peer. Pending: written, not yet seen. Warning: works, see the detail.
	// Blocked: the firewall routing context shares management, nothing is written.
	// +eda:ui:title="Default Route"
	// +eda:ui:render=`[{"condition":"field===\"Configured\"","color":"kpi_success","icon":"CheckCircleLtr","text":"Configured"},{"condition":"field===\"Advertised\"","color":"kpi_success","icon":"CheckCircleLtr","text":"Advertised"},{"condition":"field===\"Pending\"","color":"kpi_neutral","icon":"RemoveCircle","text":"Pending"},{"condition":"field===\"Warning\"","color":"kpi_warning","icon":"KpiStatusWarning","text":"Warning"},{"condition":"field===\"Blocked\"","color":"kpi_critical","icon":"AlarmCircle","text":"Blocked"}]`
	DefaultRoute string `json:"defaultRoute,omitempty"`
	// Why, with the reason code first.
	// +eda:ui:title="Default Route Detail"
	DefaultRouteDetail string `json:"defaultRouteDetail,omitempty"`
}

// ServiceStatus is one Advanced Networking service on the FortiGate.
type ServiceStatus struct {
	// +eda:ui:title="Virtual Network"
	VirtualNetwork string `json:"virtualNetwork,omitempty"`
	// +eda:ui:title="Bridge Domain"
	BridgeDomain string `json:"bridgeDomain,omitempty"`
	// +eda:ui:title="VNI"
	VNI int `json:"vni,omitempty"`
	// +eda:ui:title="EVI"
	EVI int `json:"evi,omitempty"`
	// +eda:ui:title="Route Target"
	RouteTarget string `json:"routeTarget,omitempty"`
	// FortiGate VXLAN interface for this service.
	// +eda:ui:title="Interface"
	Interface string `json:"interface,omitempty"`
	// +eda:ui:title="Message"
	Message string `json:"message,omitempty"`
}

// +kubebuilder:object:root=true
// +kubebuilder:subresource:status
// +kubebuilder:resource:scope=Namespaced
// +eda:ui:title="Firewall Interface"
// +eda:ui:defaultcolumns=".spec.firewall,.spec.tenant,.spec.name,.spec.side,.spec.address,.spec.attachment.virtualNetwork,.status.operationalState"
// +kubebuilder:printcolumn:name="Firewall",type=string,JSONPath=`.spec.firewall`
// +kubebuilder:printcolumn:name="Interface",type=string,JSONPath=`.spec.name`
// +kubebuilder:printcolumn:name="Side",type=string,JSONPath=`.spec.side`
// +kubebuilder:printcolumn:name="Address",type=string,JSONPath=`.spec.address`
// +kubebuilder:printcolumn:name="VNET",type=string,JSONPath=`.spec.attachment.virtualNetwork`
// +kubebuilder:printcolumn:name="State",type=string,JSONPath=`.status.operationalState`
// +kubebuilder:printcolumn:name="Config",type=string,JSONPath=`.status.configState`
type FirewallInterface struct {
	metav1.TypeMeta   `json:",inline"`
	metav1.ObjectMeta `json:"metadata,omitempty"`
	Spec              FirewallInterfaceSpec   `json:"spec,omitempty"`
	Status            FirewallInterfaceStatus `json:"status,omitempty"`
}

// +kubebuilder:object:root=true
type FirewallInterfaceList struct {
	metav1.TypeMeta `json:",inline"`
	metav1.ListMeta `json:"metadata,omitempty"`
	Items           []FirewallInterface `json:"items"`
}

func init() {
	SchemeBuilder.Register(&FirewallInterface{}, &FirewallInterfaceList{})
}
