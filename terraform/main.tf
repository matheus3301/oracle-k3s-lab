data "oci_identity_availability_domains" "home" {
  compartment_id = var.tenancy_ocid
}

data "oci_core_images" "ubuntu" {
  count = var.ubuntu_image_ocid == null ? 1 : 0

  compartment_id           = local.compartment_ocid
  operating_system         = "Canonical Ubuntu"
  operating_system_version = "24.04"
  shape                    = local.shape
  sort_by                  = "TIMECREATED"
  sort_order               = "DESC"

  filter {
    name   = "display_name"
    values = ["^Canonical-Ubuntu-24\\.04-aarch64-"]
    regex  = true
  }
}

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

resource "oci_core_route_table" "private" {
  compartment_id = local.compartment_ocid
  vcn_id         = oci_core_vcn.lab.id
  display_name   = "k3s-lab-private-rt"
  freeform_tags  = local.tags

  route_rules {
    destination       = "0.0.0.0/0"
    destination_type  = "CIDR_BLOCK"
    network_entity_id = oci_core_nat_gateway.lab.id
  }
}

resource "oci_core_route_table" "public" {
  compartment_id = local.compartment_ocid
  vcn_id         = oci_core_vcn.lab.id
  display_name   = "k3s-lab-public-rt"
  freeform_tags  = local.tags

  route_rules {
    destination       = "0.0.0.0/0"
    destination_type  = "CIDR_BLOCK"
    network_entity_id = oci_core_internet_gateway.lab.id
  }
}

resource "oci_core_security_list" "private" {
  #checkov:skip=CKV_OCI_16:Ingress is scoped to the instance NSG and the Bastion endpoint.
  #checkov:skip=CKV_OCI_19:This list has no ingress rules, including any allowance for TCP 22.
  compartment_id = local.compartment_ocid
  vcn_id         = oci_core_vcn.lab.id
  display_name   = "k3s-lab-private-sl"
  freeform_tags  = local.tags

  egress_security_rules {
    description = "Outbound internet for package updates, image pulls, and the tailnet."
    destination = "0.0.0.0/0"
    protocol    = "all"
    stateless   = false
  }
}

resource "oci_core_security_list" "public" {
  #checkov:skip=CKV_OCI_16:The public subnet is closed by default; the optional NLB has its own NSG.
  #checkov:skip=CKV_OCI_19:This list has no ingress rules, including any allowance for TCP 22.
  compartment_id = local.compartment_ocid
  vcn_id         = oci_core_vcn.lab.id
  display_name   = "k3s-lab-public-sl"
  freeform_tags  = local.tags
}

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

resource "oci_bastion_bastion" "bootstrap" {
  bastion_type                 = "STANDARD"
  compartment_id               = local.compartment_ocid
  target_subnet_id             = oci_core_subnet.private.id
  name                         = "k3s-lab-bastion"
  client_cidr_block_allow_list = [var.bastion_client_cidr]
  max_session_ttl_in_seconds   = 1800
  freeform_tags                = local.tags
}

resource "oci_core_network_security_group" "instance" {
  compartment_id = local.compartment_ocid
  vcn_id         = oci_core_vcn.lab.id
  display_name   = "k3s-lab-node-nsg"
  freeform_tags  = local.tags
}

resource "oci_core_network_security_group_security_rule" "bastion_ssh" {
  #checkov:skip=CKV_OCI_21:Stateful SSH tracks replies to connections from the Bastion endpoint.
  network_security_group_id = oci_core_network_security_group.instance.id
  description               = "SSH from the private endpoint of the OCI Bastion."
  direction                 = "INGRESS"
  protocol                  = "6"
  source                    = format("%s/32", oci_bastion_bastion.bootstrap.private_endpoint_ip_address)
  source_type               = "CIDR_BLOCK"
  stateless                 = false

  tcp_options {
    destination_port_range {
      min = 22
      max = 22
    }
  }
}

resource "oci_core_instance" "lab" {
  compartment_id       = local.compartment_ocid
  availability_domain  = one(data.oci_identity_availability_domains.home.availability_domains).name
  display_name         = local.instance_name
  shape                = local.shape
  preserve_boot_volume = false
  freeform_tags        = local.tags

  metadata = {
    ssh_authorized_keys = trimspace(var.ssh_public_key)
  }

  agent_config {
    is_monitoring_disabled = false
  }

  create_vnic_details {
    subnet_id        = oci_core_subnet.private.id
    assign_public_ip = false
    hostname_label   = local.instance_name
    nsg_ids          = [oci_core_network_security_group.instance.id]
  }

  instance_options {
    are_legacy_imds_endpoints_disabled = true
  }

  launch_options {
    boot_volume_type                    = "PARAVIRTUALIZED"
    network_type                        = "PARAVIRTUALIZED"
    is_pv_encryption_in_transit_enabled = true
  }

  shape_config {
    ocpus         = 2
    memory_in_gbs = 12
  }

  source_details {
    source_type             = "image"
    source_id               = local.ubuntu_image_ocid
    boot_volume_size_in_gbs = "50"
    boot_volume_vpus_per_gb = "10"
  }

  lifecycle {
    ignore_changes = [source_details[0].source_id]

    precondition {
      condition     = local.ubuntu_image_ocid != null
      error_message = "An Ubuntu 24.04 ARM64 platform image was not found for the Ampere A1. Check the OCI image list or supply ubuntu_image_ocid."
    }
  }
}
