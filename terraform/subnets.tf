resource "oci_core_subnet" "private" {
  compartment_id             = local.compartment_ocid
  vcn_id                     = oci_core_vcn.lab.id
  cidr_block                 = local.private_subnet_cidr
  display_name               = "k3s-lab-private"
  dns_label                  = "private"
  prohibit_public_ip_on_vnic = true
  route_table_id             = oci_core_route_table.private.id
  security_list_ids          = [oci_core_security_list.private.id]
  freeform_tags              = local.tags
}

resource "oci_core_subnet" "public" {
  compartment_id             = local.compartment_ocid
  vcn_id                     = oci_core_vcn.lab.id
  cidr_block                 = local.public_subnet_cidr
  display_name               = "k3s-lab-public"
  dns_label                  = "public"
  prohibit_public_ip_on_vnic = false
  route_table_id             = oci_core_route_table.public.id
  security_list_ids          = [oci_core_security_list.public.id]
  freeform_tags              = local.tags
}
