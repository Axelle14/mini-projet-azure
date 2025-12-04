#!/usr/bin/env bash
set -euo pipefail

#############################
# VARIABLES (all variablisés)
#############################
RG="rg-mini-projet"
LOCATION="canadacentral"

VM_NAME="mini-vm"
VM_SIZE="Standard_B1s"          # change here if you want another size
ADMIN_USER="azureuser"
TAG="mini-projet"

DISK_SIZE_GB=30                 # EBS size equivalent
PUBLIC_IP_NAME="pip-mini"
NSG_NAME="nsg-mini"
VNET_NAME="vnet-mini"
SUBNET_NAME="subnet-mini"
NIC_NAME="nic-mini"

IP_FILE="ip_vm.txt"


#######################################
# MODULE 1: create_vm (EC2 → Azure VM)
#######################################
create_vm() {
  echo "==> Creating resource group $RG"
  az group create \
    --name "$RG" \
    --location "$LOCATION" \
    --output none

  echo "==> Creating virtual network + subnet"
  az network vnet create \
    --resource-group "$RG" \
    --name "$VNET_NAME" \
    --address-prefixes 10.0.0.0/16 \
    --subnet-name "$SUBNET_NAME" \
    --subnet-prefix 10.0.1.0/24 \
    --output none

  echo "==> Creating NIC (will use NSG + Public IP later)"
  az network nic create \
    --resource-group "$RG" \
    --name "$NIC_NAME" \
    --vnet-name "$VNET_NAME" \
    --subnet "$SUBNET_NAME" \
    --network-security-group "$NSG_NAME" \
    --public-ip-address "$PUBLIC_IP_NAME" \
    --output none || true   # ignore if NSG/PIP not ready yet, we'll fix after

  echo "==> Creating Ubuntu VM"
  az vm create \
    --resource-group "$RG" \
    --name "$VM_NAME" \
    --nics "$NIC_NAME" \
    --image Ubuntu2204 \
    --size "$VM_SIZE" \
    --admin-username "$ADMIN_USER" \
    --ssh-key-values "$(cat ~/.ssh/id_rsa.pub)" \
    --tags project="$TAG" \
    --output none
}


#########################################
# MODULE 2: create_disk (EBS → data disk)
#########################################
create_disk() {
  echo "==> Creating managed data disk (${DISK_SIZE_GB}GB)"
  az disk create \
    --resource-group "$RG" \
    --name "${VM_NAME}-data-disk" \
    --size-gb "$DISK_SIZE_GB" \
    --sku Standard_LRS \
    --output none

  echo "==> Attaching data disk to VM"
  az vm disk attach \
    --resource-group "$RG" \
    --vm-name "$VM_NAME" \
    --name "${VM_NAME}-data-disk" \
    --output none
}


#############################################
# MODULE 3: create_public_ip (Elastic IP → PIP)
#############################################
create_public_ip() {
  echo "==> Creating public IP"
  az network public-ip create \
    --resource-group "$RG" \
    --name "$PUBLIC_IP_NAME" \
    --location "$LOCATION" \
    --allocation-method Static \
    --sku Basic \
    --output none
}


######################################################
# MODULE 4: create_nsg (Security Group opening 80/443)
######################################################
create_nsg() {
  echo "==> Creating NSG"
  az network nsg create \
    --resource-group "$RG" \
    --name "$NSG_NAME" \
    --location "$LOCATION" \
    --output none

  echo "==> Adding rule: HTTP (80)"
  az network nsg rule create \
    --resource-group "$RG" \
    --nsg-name "$NSG_NAME" \
    --name allow-http \
    --priority 100 \
    --access Allow \
    --protocol Tcp \
    --direction Inbound \
    --source-address-prefixes '*' \
    --source-port-ranges '*' \
    --destination-port-ranges 80 \
    --output none || true

  echo "==> Adding rule: HTTPS (443)"
  az network nsg rule create \
    --resource-group "$RG" \
    --nsg-name "$NSG_NAME" \
    --name allow-https \
    --priority 110 \
    --access Allow \
    --protocol Tcp \
    --direction Inbound \
    --source-address-prefixes '*' \
    --source-port-ranges '*' \
    --destination-port-ranges 443 \
    --output none || true
}


##########################################
# Install nginx and save public IP to file
##########################################
install_nginx_and_save_ip() {
  echo "==> Getting public IP"
  PUBLIC_IP=$(az network public-ip show \
    --resource-group "$RG" \
    --name "$PUBLIC_IP_NAME" \
    --query ipAddress -o tsv)

  echo "$PUBLIC_IP" > "$IP_FILE"
  echo "Public IP saved to $IP_FILE: $PUBLIC_IP"

  echo "==> Installing nginx on VM"
  az vm run-command invoke \
    --resource-group "$RG" \
    --name "$VM_NAME" \
    --command-id RunShellScript \
    --scripts "sudo apt-get update && sudo apt-get install -y nginx" \
    --output none
}


#########
#  MAIN
#########
main() {
  # order matters a bit: RG + NSG + PIP, then VM, then disk, then nginx
  create_nsg
  create_public_ip
  create_vm
  create_disk
  install_nginx_and_save_ip

  echo "==> Deployment complete!"
  echo "   -> Public IP is: $(cat "$IP_FILE")"
  echo "   Open http://$(cat "$IP_FILE") in your browser."
}

main
