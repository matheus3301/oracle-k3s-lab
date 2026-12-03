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
