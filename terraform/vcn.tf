resource "oci_core_vcn" "lab" {
  compartment_id = local.compartment_ocid
  cidr_blocks    = [local.vcn_cidr]
  display_name   = "k3s-lab-vcn"
  dns_label      = "k3slab"
  freeform_tags  = local.tags
}

resource "oci_core_nat_gateway" "lab" {
  compartment_id = local.compartment_ocid
  vcn_id         = oci_core_vcn.lab.id
  display_name   = "k3s-lab-nat"
  freeform_tags  = local.tags
}

resource "oci_core_internet_gateway" "lab" {
  compartment_id = local.compartment_ocid
  vcn_id         = oci_core_vcn.lab.id
  display_name   = "k3s-lab-igw"
  enabled        = true
  freeform_tags  = local.tags
}
