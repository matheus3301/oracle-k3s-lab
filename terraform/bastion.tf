resource "oci_bastion_bastion" "bootstrap" {
  bastion_type                 = "STANDARD"
  compartment_id               = local.compartment_ocid
  target_subnet_id             = oci_core_subnet.private.id
  name                         = "k3s-lab-bastion"
  client_cidr_block_allow_list = [var.bastion_client_cidr]
  max_session_ttl_in_seconds   = 1800
  freeform_tags                = local.tags
}
