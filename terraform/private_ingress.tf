resource "oci_core_network_security_group" "private_ingress" {
  count = var.enable_private_ingress ? 1 : 0

  compartment_id = local.compartment_ocid
  vcn_id         = oci_core_vcn.lab.id
  display_name   = "k3s-lab-private-nlb-nsg"
  freeform_tags  = local.tags
}

resource "oci_core_network_security_group_security_rule" "private_listener" {
  #checkov:skip=CKV_OCI_21:Stateful HTTP tracks replies to the instance security group.
  count = var.enable_private_ingress ? 1 : 0

  network_security_group_id = oci_core_network_security_group.private_ingress[0].id
  description               = "Accept HTTP from the lab subnet router."
  direction                 = "INGRESS"
  protocol                  = "6"
  source                    = oci_core_network_security_group.instance.id
  source_type               = "NETWORK_SECURITY_GROUP"
  stateless                 = false

  tcp_options {
    destination_port_range {
      min = 80
      max = 80
    }
  }
}

resource "oci_core_network_security_group_security_rule" "private_to_backend" {
  count = var.enable_private_ingress ? 1 : 0

  network_security_group_id = oci_core_network_security_group.private_ingress[0].id
  description               = "Forward HTTP to the private Istio gateway NodePort."
  direction                 = "EGRESS"
  protocol                  = "6"
  destination               = oci_core_network_security_group.instance.id
  destination_type          = "NETWORK_SECURITY_GROUP"
  stateless                 = false

  tcp_options {
    destination_port_range {
      min = local.private_ingress_node_port
      max = local.private_ingress_node_port
    }
  }
}

resource "oci_core_network_security_group_security_rule" "from_private_ingress" {
  #checkov:skip=CKV_OCI_21:Stateful backend traffic tracks replies to the private load balancer.
  count = var.enable_private_ingress ? 1 : 0

  network_security_group_id = oci_core_network_security_group.instance.id
  description               = "Accept the private Istio gateway NodePort from the private NLB."
  direction                 = "INGRESS"
  protocol                  = "6"
  source                    = oci_core_network_security_group.private_ingress[0].id
  source_type               = "NETWORK_SECURITY_GROUP"
  stateless                 = false

  tcp_options {
    destination_port_range {
      min = local.private_ingress_node_port
      max = local.private_ingress_node_port
    }
  }
}

resource "oci_network_load_balancer_network_load_balancer" "private_ingress" {
  count = var.enable_private_ingress ? 1 : 0

  compartment_id                 = local.compartment_ocid
  display_name                   = "k3s-lab-private-nlb"
  subnet_id                      = oci_core_subnet.private.id
  is_private                     = true
  nlb_ip_version                 = "IPV4"
  assigned_private_ipv4          = local.private_ingress_address
  is_preserve_source_destination = false
  network_security_group_ids     = [oci_core_network_security_group.private_ingress[0].id]
  freeform_tags                  = local.tags

  lifecycle {
    precondition {
      condition     = !contains(values(var.ingress_node_ports), local.private_ingress_node_port)
      error_message = "Reserve NodePort 31080 for the private Istio gateway when private ingress is enabled."
    }
  }
}

resource "oci_network_load_balancer_backend_set" "private_ingress" {
  count = var.enable_private_ingress ? 1 : 0

  network_load_balancer_id = oci_network_load_balancer_network_load_balancer.private_ingress[0].id
  name                     = "http"
  policy                   = "FIVE_TUPLE"
  is_preserve_source       = false

  health_checker {
    protocol = "TCP"
    port     = local.private_ingress_node_port
  }
}

resource "oci_network_load_balancer_backend" "private_ingress" {
  count = var.enable_private_ingress ? 1 : 0

  network_load_balancer_id = oci_network_load_balancer_network_load_balancer.private_ingress[0].id
  backend_set_name         = oci_network_load_balancer_backend_set.private_ingress[0].name
  ip_address               = oci_core_instance.lab.private_ip
  port                     = local.private_ingress_node_port
}

resource "oci_network_load_balancer_listener" "private_ingress" {
  count = var.enable_private_ingress ? 1 : 0

  network_load_balancer_id = oci_network_load_balancer_network_load_balancer.private_ingress[0].id
  default_backend_set_name = oci_network_load_balancer_backend_set.private_ingress[0].name
  name                     = "http"
  port                     = 80
  protocol                 = "TCP"
}
