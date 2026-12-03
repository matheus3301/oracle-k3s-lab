output "bastion_ocid" {
  description = "OCI Bastion OCID used to open a temporary SSH port-forwarding session."
  value       = oci_bastion_bastion.bootstrap.id
}

output "instance_ocid" {
  description = "OCID of the Ubuntu Ampere A1 lab instance."
  value       = oci_core_instance.lab.id
}

output "instance_private_ip" {
  description = "Private IPv4 address of the lab instance in OCI."
  value       = oci_core_instance.lab.private_ip
}

output "network_load_balancer_public_ip" {
  description = "Public IPv4 address of the optional OCI Network Load Balancer."
  value = one(flatten([
    for nlb in oci_network_load_balancer_network_load_balancer.ingress : [
      for address in nlb.ip_addresses : address.ip_address if address.is_public
    ]
  ]))
}

output "private_ingress_route" {
  description = "The private NLB IPv4 host route to advertise to the tailnet when private ingress is enabled."
  value = one([
    for nlb in oci_network_load_balancer_network_load_balancer.private_ingress : "${nlb.assigned_private_ipv4}/32"
  ])
}

output "private_subnet_ocid" {
  description = "OCID of the private regional subnet."
  value       = oci_core_subnet.private.id
}

output "public_subnet_ocid" {
  description = "OCID of the public regional subnet reserved for ingress."
  value       = oci_core_subnet.public.id
}

output "vcn_ocid" {
  description = "OCID of the São Paulo lab VCN."
  value       = oci_core_vcn.lab.id
}
