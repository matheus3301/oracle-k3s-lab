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
      condition = length(setintersection(
        toset(values(var.ingress_node_ports)),
        toset([for listener in local.private_listeners : listener.node_port]),
      )) == 0
      error_message = "Reserve NodePorts 31053, 31080, and 31443 when private ingress is enabled."
    }
  }
}

resource "oci_network_load_balancer_backend_set" "private_ingress" {
  for_each = local.private_listeners

  network_load_balancer_id = oci_network_load_balancer_network_load_balancer.private_ingress[0].id
  name                     = each.key
  policy                   = "FIVE_TUPLE"
  is_preserve_source       = false

  health_checker {
    protocol = "TCP"
    port     = each.value.node_port
  }
}

resource "oci_network_load_balancer_backend" "private_ingress" {
  for_each = local.private_listeners

  network_load_balancer_id = oci_network_load_balancer_network_load_balancer.private_ingress[0].id
  backend_set_name         = oci_network_load_balancer_backend_set.private_ingress[each.key].name
  ip_address               = oci_core_instance.lab.private_ip
  port                     = each.value.node_port
}

resource "oci_network_load_balancer_listener" "private_ingress" {
  for_each = local.private_listeners

  network_load_balancer_id = oci_network_load_balancer_network_load_balancer.private_ingress[0].id
  default_backend_set_name = oci_network_load_balancer_backend_set.private_ingress[each.key].name
  name                     = each.key
  port                     = each.value.port
  protocol                 = each.value.protocol
}
