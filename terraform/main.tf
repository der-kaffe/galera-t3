terraform {
  required_providers {
    libvirt = {
      source  = "dmacvicar/libvirt"
      version = "0.7.6" # Versión fijada por estabilidad
    }
    local = {
      source  = "hashicorp/local"
      version = "~> 2.0"
    }
  }
}

provider "libvirt" {
  uri = "qemu:///system"
}

resource "libvirt_volume" "os_image" {
  name   = "debian-12-base.qcow2"
  pool   = "default"
  source = "https://cloud.debian.org/images/cloud/bookworm/latest/debian-12-generic-amd64.qcow2"
  format = "qcow2"
}

resource "libvirt_volume" "node_disk" {
  count          = 3
  name           = "galera-disk-${count.index}.qcow2"
  pool           = "default"
  base_volume_id = libvirt_volume.os_image.id
  size           = 10737418240 # 10GB
}

resource "libvirt_cloudinit_disk" "commoninit" {
  name      = "commoninit.iso"
  pool      = "default"
  meta_data = "" # Esto soluciona el "Missing required argument"
  user_data = <<EOF
#cloud-config
users:
  - name: root
    ssh_authorized_keys:
      - ${file("~/.ssh/id_rsa.pub")}
ssh_pwauth: True
chpasswd:
  list: |
     root:galera123
  expire: False
EOF
}

resource "libvirt_domain" "galera_node" {
  count  = 3
  name   = "galera-node-${count.index + 1}"
  memory = "2048"
  vcpu   = 2

  cloudinit = libvirt_cloudinit_disk.commoninit.id

  network_interface {
    network_name   = "default"
    wait_for_lease = true
  }

  disk {
    volume_id = libvirt_volume.node_disk[count.index].id
  }

  console {
    type        = "pty"
    target_port = "0"
    target_type = "serial"
  }
}

resource "local_file" "ansible_inventory" {
  filename = "../ansible/inventory.ini"
  content  = <<EOT
[galera_cluster]
%{ for i, node in libvirt_domain.galera_node ~}
nodo${i+1} ansible_host=${node.network_interface.0.addresses.0}
%{ endfor ~}

[galera_cluster:vars]
ansible_user=root
ansible_ssh_private_key_file=~/.ssh/id_rsa
ansible_ssh_common_args='-o StrictHostKeyChecking=no'
EOT
}
