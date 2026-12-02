resource "oci_core_network_security_group" "ingress" {
  count = length(var.ingress_node_ports) > 0 ? 1 : 0

  compartment_id = local.compartment_ocid
  vcn_id         = oci_core_vcn.lab.id
  display_name   = "k3s-lab-nlb-nsg"
  freeform_tags  = local.tags
}

resource "oci_core_network_security_group_security_rule" "listener" {
  #checkov:skip=CKV_OCI_21:Stateful HTTP and HTTPS listeners track replies without a broad response rule.
  for_each = var.ingress_node_ports

  network_security_group_id = oci_core_network_security_group.ingress[0].id
  description               = format("Public %s listener.", each.key)
  direction                 = "INGRESS"
  protocol                  = "6"
  source                    = "0.0.0.0/0"
  source_type               = "CIDR_BLOCK"
  stateless                 = false

  tcp_options {
    destination_port_range {
      min = local.public_listener_ports[each.key]
      max = local.public_listener_ports[each.key]
    }
  }
}

resource "oci_core_network_security_group_security_rule" "to_backend" {
  for_each = var.ingress_node_ports

  network_security_group_id = oci_core_network_security_group.ingress[0].id
  description               = format("Forward %s to the Istio gateway NodePort.", each.key)
  direction                 = "EGRESS"
  protocol                  = "6"
  destination               = oci_core_network_security_group.instance.id
  destination_type          = "NETWORK_SECURITY_GROUP"
  stateless                 = false

  tcp_options {
    destination_port_range {
      min = each.value
      max = each.value
    }
  }
}

resource "oci_core_network_security_group_security_rule" "from_ingress" {
  #checkov:skip=CKV_OCI_21:Stateful backend traffic tracks replies to the NLB security group.
  for_each = var.ingress_node_ports

  network_security_group_id = oci_core_network_security_group.instance.id
  description               = format("Accept %s from the Network Load Balancer.", each.key)
  direction                 = "INGRESS"
  protocol                  = "6"
  source                    = oci_core_network_security_group.ingress[0].id
  source_type               = "NETWORK_SECURITY_GROUP"
  stateless                 = false

  tcp_options {
    destination_port_range {
      min = each.value
      max = each.value
    }
  }
}

resource "oci_network_load_balancer_network_load_balancer" "ingress" {
  count = length(var.ingress_node_ports) > 0 ? 1 : 0

  compartment_id             = local.compartment_ocid
  display_name               = "k3s-lab-nlb"
  subnet_id                  = oci_core_subnet.public.id
  is_private                 = false
  nlb_ip_version             = "IPV4"
  network_security_group_ids = [oci_core_network_security_group.ingress[0].id]
  freeform_tags              = local.tags
}

resource "oci_network_load_balancer_backend_set" "ingress" {
  for_each = var.ingress_node_ports

  network_load_balancer_id = oci_network_load_balancer_network_load_balancer.ingress[0].id
  name                     = each.key
  policy                   = "FIVE_TUPLE"
  is_preserve_source       = false

  health_checker {
    protocol = "TCP"
    port     = each.value
  }
}

resource "oci_network_load_balancer_backend" "instance" {
  for_each = var.ingress_node_ports

  network_load_balancer_id = oci_network_load_balancer_network_load_balancer.ingress[0].id
  backend_set_name         = oci_network_load_balancer_backend_set.ingress[each.key].name
  ip_address               = oci_core_instance.lab.private_ip
  port                     = each.value
}

resource "oci_network_load_balancer_listener" "ingress" {
  for_each = var.ingress_node_ports

  network_load_balancer_id = oci_network_load_balancer_network_load_balancer.ingress[0].id
  default_backend_set_name = oci_network_load_balancer_backend_set.ingress[each.key].name
  name                     = each.key
  port                     = local.public_listener_ports[each.key]
  protocol                 = "TCP"
}
