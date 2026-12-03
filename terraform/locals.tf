locals {
  region           = "sa-saopaulo-1"
  compartment_ocid = coalesce(var.compartment_ocid, var.tenancy_ocid)
  instance_name    = "k3s-lab-01"
  shape            = "VM.Standard.A1.Flex"

  vcn_cidr            = "10.70.0.0/16"
  private_subnet_cidr = "10.70.20.0/24"
  public_subnet_cidr  = "10.70.10.0/24"

  private_ingress_address = cidrhost(local.private_subnet_cidr, 10)

  private_listeners = var.enable_private_ingress ? {
    http  = { port = 80, node_port = 31080, protocol = "TCP" }
    https = { port = 443, node_port = 31443, protocol = "TCP" }
  } : {}

  ubuntu_image_ocid = var.ubuntu_image_ocid != null ? var.ubuntu_image_ocid : try(data.oci_core_images.ubuntu[0].images[0].id, null)

  public_listener_ports = {
    http  = 80
    https = 443
  }

  tags = {
    ManagedBy = "Terraform"
    Project   = "oracle-k3s-lab"
  }
}
