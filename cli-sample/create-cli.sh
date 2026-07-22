#!/bin/bash

set -e

# Configuration
LOCATION="${LOCATION:-swedencentral}"
RG="${RG:-dagrg-prd-rg-01}"
PREFIX="${PREFIX:-rfp}"
CLUSTER="${CLUSTER:-myAKSAutomaticCluster01}"
DEPLOYMENT_MODE="${DEPLOYMENT_MODE:-custom}"  # hosted | custom
SERVICE_CIDR="${SERVICE_CIDR:-172.20.0.0/16}"
DNS_SERVICE_IP="${DNS_SERVICE_IP:-172.20.0.10}"
UDR_NAME="${UDR_NAME:-${PREFIX}-aks-udr}"
UDR_DEFAULT_ROUTE_NAME="${UDR_DEFAULT_ROUTE_NAME:-default-route}"
UDR_DEFAULT_ROUTE_PREFIX="${UDR_DEFAULT_ROUTE_PREFIX:-0.0.0.0/0}"
UDR_DEFAULT_NEXT_HOP_TYPE="${UDR_DEFAULT_NEXT_HOP_TYPE:-Internet}" # Internet | VirtualAppliance
UDR_DEFAULT_NEXT_HOP_IP="${UDR_DEFAULT_NEXT_HOP_IP:-}"
NAT_GW_NAME="${NAT_GW_NAME:-${PREFIX}-aks-nat}"
NAT_GW_PIP_NAME="${NAT_GW_PIP_NAME:-${PREFIX}-aks-nat-pip}"

if [[ "$DEPLOYMENT_MODE" != "hosted" && "$DEPLOYMENT_MODE" != "custom" ]]; then
    echo "ERROR: DEPLOYMENT_MODE must be 'hosted' or 'custom'"
    exit 1
fi

echo "Deployment mode: $DEPLOYMENT_MODE"


# Helper function for existence checks
resource_exists() {
    local output=$1
    [[ -n "$output" && "$output" != "null" ]]
}

# Create resource group if it doesn't exist
echo "Checking resource group: $RG"
RG_EXISTS=$(az group exists --name "$RG" -o tsv)
if [ "$RG_EXISTS" = "true" ]; then
    echo "✓ Resource group already exists: $RG"
else
    echo "Creating resource group: $RG"
    az group create --name "$RG" --location "$LOCATION"
fi

# Create VNet and subnets
VNET_NAME="${PREFIX}-vnet"
AKS_NODE_SUBNET_NAME="${PREFIX}-aks-node-subnet"
AKS_SYSTEM_SUBNET_NAME="${PREFIX}-aks-system-subnet"
AKS_APISERVER_SUBNET_NAME="${PREFIX}-aks-apiserver-subnet"
FIREWALL_SUBNET_NAME="AzureFirewallSubnet"

# Check if VNet exists
echo "Checking VNet: $VNET_NAME"
VNET=$(az network vnet show --resource-group "$RG" --name "$VNET_NAME" -o tsv --query id 2>/dev/null || echo "")
if resource_exists "$VNET"; then
    echo "✓ VNet already exists: $VNET_NAME"
else
    echo "Creating VNet: $VNET_NAME"
    az network vnet create \
        --resource-group "$RG" \
        --name "$VNET_NAME" \
        --address-prefix 10.0.0.0/16 \
        --location "$LOCATION"
fi

# Check if AKS node subnet exists
echo "Checking AKS node subnet: $AKS_NODE_SUBNET_NAME"
AKS_NODE_SUBNET=$(az network vnet subnet show --resource-group "$RG" --vnet-name "$VNET_NAME" --name "$AKS_NODE_SUBNET_NAME" -o tsv --query id 2>/dev/null || echo "")
if resource_exists "$AKS_NODE_SUBNET"; then
    echo "✓ AKS node subnet already exists: $AKS_NODE_SUBNET_NAME"
else
    echo "Creating AKS node subnet"
    az network vnet subnet create \
        --resource-group "$RG" \
        --vnet-name "$VNET_NAME" \
        --name "$AKS_NODE_SUBNET_NAME" \
        --address-prefix 10.0.3.0/24
fi

# Check if AKS system subnet exists
echo "Checking AKS system subnet: $AKS_SYSTEM_SUBNET_NAME"
AKS_SYSTEM_SUBNET=$(az network vnet subnet show --resource-group "$RG" --vnet-name "$VNET_NAME" --name "$AKS_SYSTEM_SUBNET_NAME" -o tsv --query id 2>/dev/null || echo "")
if resource_exists "$AKS_SYSTEM_SUBNET"; then
    echo "✓ AKS system subnet already exists: $AKS_SYSTEM_SUBNET_NAME"
else
    echo "Creating AKS system subnet"
    az network vnet subnet create \
        --resource-group "$RG" \
        --vnet-name "$VNET_NAME" \
        --name "$AKS_SYSTEM_SUBNET_NAME" \
        --address-prefix 10.0.4.0/24
fi

# Check if AKS API server subnet exists
echo "Checking AKS API server subnet: $AKS_APISERVER_SUBNET_NAME"
AKS_APISERVER_SUBNET=$(az network vnet subnet show --resource-group "$RG" --vnet-name "$VNET_NAME" --name "$AKS_APISERVER_SUBNET_NAME" -o tsv --query id 2>/dev/null || echo "")
if resource_exists "$AKS_APISERVER_SUBNET"; then
    echo "✓ AKS API server subnet already exists: $AKS_APISERVER_SUBNET_NAME"
else
    echo "Creating AKS API server subnet"
    az network vnet subnet create \
        --resource-group "$RG" \
        --vnet-name "$VNET_NAME" \
        --name "$AKS_APISERVER_SUBNET_NAME" \
        --address-prefix 10.0.5.0/28
fi

# Get subnet IDs
AKS_NODE_SUBNET_ID=$(az network vnet subnet show \
    --resource-group "$RG" \
    --vnet-name "$VNET_NAME" \
    --name "$AKS_NODE_SUBNET_NAME" \
    --query id -o tsv)

AKS_SYSTEM_SUBNET_ID=$(az network vnet subnet show \
    --resource-group "$RG" \
    --vnet-name "$VNET_NAME" \
    --name "$AKS_SYSTEM_SUBNET_NAME" \
    --query id -o tsv)

AKS_APISERVER_SUBNET_ID=$(az network vnet subnet show \
    --resource-group "$RG" \
    --vnet-name "$VNET_NAME" \
    --name "$AKS_APISERVER_SUBNET_NAME" \
    --query id -o tsv)

if [[ "$DEPLOYMENT_MODE" == "custom" ]]; then
    # AKS custom VNet requires a user-assigned managed identity.
    UAMI_NAME="${PREFIX}-aks-uami"

    echo "Checking user-assigned identity: $UAMI_NAME"
    UAMI_ID=$(az identity show --resource-group "$RG" --name "$UAMI_NAME" -o tsv --query id 2>/dev/null || echo "")
    if resource_exists "$UAMI_ID"; then
        echo "✓ User-assigned identity already exists: $UAMI_NAME"
    else
        echo "Creating user-assigned identity for AKS"
        az identity create \
            --resource-group "$RG" \
            --name "$UAMI_NAME" \
            --location "$LOCATION"
    fi

    UAMI_ID=$(az identity show --resource-group "$RG" --name "$UAMI_NAME" -o tsv --query id)
    UAMI_PRINCIPAL_ID=$(az identity show --resource-group "$RG" --name "$UAMI_NAME" -o tsv --query principalId)

    echo "Checking Network Contributor role assignment on VNet"
    UAMI_NETWORK_ROLE=$(az role assignment list \
        --assignee-object-id "$UAMI_PRINCIPAL_ID" \
        --scope "$VNET" \
        --query "[?roleDefinitionName=='Network Contributor'] | length(@)" \
        -o tsv 2>/dev/null || echo "0")
    if [[ "$UAMI_NETWORK_ROLE" -gt 0 ]]; then
        echo "✓ Network Contributor already assigned to identity on VNet"
    else
        echo "Assigning Network Contributor to identity on VNet"
        az role assignment create \
            --assignee-object-id "$UAMI_PRINCIPAL_ID" \
            --assignee-principal-type ServicePrincipal \
            --role "Network Contributor" \
            --scope "$VNET"
    fi

    echo "Checking route table for UDR mode: $UDR_NAME"
    UDR_ID=$(az network route-table show --resource-group "$RG" --name "$UDR_NAME" -o tsv --query id 2>/dev/null || echo "")
    if resource_exists "$UDR_ID"; then
        echo "✓ Route table already exists: $UDR_NAME"
    else
        echo "Creating route table for AKS UDR mode"
        az network route-table create \
            --resource-group "$RG" \
            --name "$UDR_NAME" \
            --location "$LOCATION"
    fi

    echo "Checking default route in route table"
    UDR_DEFAULT_ROUTE_ID=$(az network route-table route show \
        --resource-group "$RG" \
        --route-table-name "$UDR_NAME" \
        --name "$UDR_DEFAULT_ROUTE_NAME" \
        -o tsv --query id 2>/dev/null || echo "")
    if resource_exists "$UDR_DEFAULT_ROUTE_ID"; then
        echo "✓ Default route already exists: $UDR_DEFAULT_ROUTE_NAME"
    else
        echo "Creating default route: $UDR_DEFAULT_ROUTE_PREFIX -> $UDR_DEFAULT_NEXT_HOP_TYPE"
        if [[ "$UDR_DEFAULT_NEXT_HOP_TYPE" == "VirtualAppliance" && -z "$UDR_DEFAULT_NEXT_HOP_IP" ]]; then
            echo "ERROR: UDR_DEFAULT_NEXT_HOP_IP must be set when UDR_DEFAULT_NEXT_HOP_TYPE=VirtualAppliance"
            exit 1
        fi

        if [[ "$UDR_DEFAULT_NEXT_HOP_TYPE" == "VirtualAppliance" ]]; then
            az network route-table route create \
                --resource-group "$RG" \
                --route-table-name "$UDR_NAME" \
                --name "$UDR_DEFAULT_ROUTE_NAME" \
                --address-prefix "$UDR_DEFAULT_ROUTE_PREFIX" \
                --next-hop-type "$UDR_DEFAULT_NEXT_HOP_TYPE" \
                --next-hop-ip-address "$UDR_DEFAULT_NEXT_HOP_IP"
        else
            az network route-table route create \
                --resource-group "$RG" \
                --route-table-name "$UDR_NAME" \
                --name "$UDR_DEFAULT_ROUTE_NAME" \
                --address-prefix "$UDR_DEFAULT_ROUTE_PREFIX" \
                --next-hop-type "$UDR_DEFAULT_NEXT_HOP_TYPE"
        fi
    fi

    UDR_ID=$(az network route-table show --resource-group "$RG" --name "$UDR_NAME" -o tsv --query id)

    echo "Checking route table association on AKS node subnet"
    NODE_SUBNET_RT_ID=$(az network vnet subnet show \
        --resource-group "$RG" \
        --vnet-name "$VNET_NAME" \
        --name "$AKS_NODE_SUBNET_NAME" \
        --query "routeTable.id" -o tsv 2>/dev/null || echo "")
    if [[ "$NODE_SUBNET_RT_ID" == "$UDR_ID" ]]; then
        echo "✓ AKS node subnet already associated with route table"
    else
        echo "Associating route table to AKS node subnet"
        az network vnet subnet update \
            --resource-group "$RG" \
            --vnet-name "$VNET_NAME" \
            --name "$AKS_NODE_SUBNET_NAME" \
            --route-table "$UDR_ID"
    fi

    echo "Checking route table association on AKS system subnet"
    SYSTEM_SUBNET_RT_ID=$(az network vnet subnet show \
        --resource-group "$RG" \
        --vnet-name "$VNET_NAME" \
        --name "$AKS_SYSTEM_SUBNET_NAME" \
        --query "routeTable.id" -o tsv 2>/dev/null || echo "")
    if [[ "$SYSTEM_SUBNET_RT_ID" == "$UDR_ID" ]]; then
        echo "✓ AKS system subnet already associated with route table"
    else
        echo "Associating route table to AKS system subnet"
        az network vnet subnet update \
            --resource-group "$RG" \
            --vnet-name "$VNET_NAME" \
            --name "$AKS_SYSTEM_SUBNET_NAME" \
            --route-table "$UDR_ID"
    fi

    echo "Checking NAT gateway public IP: $NAT_GW_PIP_NAME"
    NAT_GW_PIP_ID=$(az network public-ip show --resource-group "$RG" --name "$NAT_GW_PIP_NAME" -o tsv --query id 2>/dev/null || echo "")
    if resource_exists "$NAT_GW_PIP_ID"; then
        echo "✓ NAT gateway public IP already exists: $NAT_GW_PIP_NAME"
    else
        echo "Creating NAT gateway public IP"
        az network public-ip create \
            --resource-group "$RG" \
            --name "$NAT_GW_PIP_NAME" \
            --location "$LOCATION" \
            --allocation-method Static \
            --sku Standard
    fi
            NAT_GW_PIP_ID=$(az network public-ip show --resource-group "$RG" --name "$NAT_GW_PIP_NAME" -o tsv --query id)

    echo "Checking NAT gateway: $NAT_GW_NAME"
    NAT_GW_ID=$(az network nat gateway show --resource-group "$RG" --name "$NAT_GW_NAME" -o tsv --query id 2>/dev/null || echo "")
    if resource_exists "$NAT_GW_ID"; then
        echo "✓ NAT gateway already exists: $NAT_GW_NAME"
    else
        echo "Creating NAT gateway"
        az network nat gateway create \
            --resource-group "$RG" \
            --name "$NAT_GW_NAME" \
            --location "$LOCATION" \
            --public-ip-addresses "$NAT_GW_PIP_NAME" \
            --idle-timeout 10
    fi
    NAT_GW_ID=$(az network nat gateway show --resource-group "$RG" --name "$NAT_GW_NAME" -o tsv --query id)

    echo "Checking NAT gateway public IP association"
    NAT_GW_PUBLIC_IP_IDS=$(az network nat gateway show \
        --resource-group "$RG" \
        --name "$NAT_GW_NAME" \
        --query "publicIpAddresses[].id" -o tsv 2>/dev/null || echo "")
    if echo "$NAT_GW_PUBLIC_IP_IDS" | grep -Fxq "$NAT_GW_PIP_ID"; then
        echo "✓ NAT gateway already has public IP associated"
    else
        echo "Associating public IP to NAT gateway"
        az network nat gateway update \
            --resource-group "$RG" \
            --name "$NAT_GW_NAME" \
            --public-ip-addresses "$NAT_GW_PIP_NAME"
    fi

    echo "Checking AKS node subnet NAT gateway association"
    NODE_SUBNET_NAT_ID=$(az network vnet subnet show \
        --resource-group "$RG" \
        --vnet-name "$VNET_NAME" \
        --name "$AKS_NODE_SUBNET_NAME" \
        --query "natGateway.id" -o tsv 2>/dev/null || echo "")
    if [[ "$NODE_SUBNET_NAT_ID" == "$NAT_GW_ID" ]]; then
        echo "✓ AKS node subnet already associated with NAT gateway"
    else
        echo "Associating NAT gateway to AKS node subnet"
        az network vnet subnet update \
            --resource-group "$RG" \
            --vnet-name "$VNET_NAME" \
            --name "$AKS_NODE_SUBNET_NAME" \
            --nat-gateway "$NAT_GW_NAME"
    fi

    echo "Checking AKS system subnet NAT gateway association"
    SYSTEM_SUBNET_NAT_ID=$(az network vnet subnet show \
        --resource-group "$RG" \
        --vnet-name "$VNET_NAME" \
        --name "$AKS_SYSTEM_SUBNET_NAME" \
        --query "natGateway.id" -o tsv 2>/dev/null || echo "")
    if [[ "$SYSTEM_SUBNET_NAT_ID" == "$NAT_GW_ID" ]]; then
        echo "✓ AKS system subnet already associated with NAT gateway"
    else
        echo "Associating NAT gateway to AKS system subnet"
        az network vnet subnet update \
            --resource-group "$RG" \
            --vnet-name "$VNET_NAME" \
            --name "$AKS_SYSTEM_SUBNET_NAME" \
            --nat-gateway "$NAT_GW_NAME"
    fi
fi


# Create AKS cluster with VNet integration
echo "Checking AKS cluster: $CLUSTER"
AKS_CLUSTER=$(az aks show --resource-group "$RG" --name "$CLUSTER" -o tsv --query id 2>/dev/null || echo "")
if resource_exists "$AKS_CLUSTER"; then
    echo "✓ AKS cluster already exists: $CLUSTER"
else
    echo "Creating AKS cluster"
    if [[ "$DEPLOYMENT_MODE" == "custom" ]]; then
        az aks create --resource-group "$RG" --name "$CLUSTER" \
            --sku automatic \
            --enable-managed-identity \
            --assign-identity "$UAMI_ID" \
            --no-ssh-key \
            --enable-hosted-system \
            --vnet-subnet-id "$AKS_NODE_SUBNET_ID" \
            --system-node-subnet-id "$AKS_SYSTEM_SUBNET_ID" \
            --node-subnet-id "$AKS_NODE_SUBNET_ID" \
            --apiserver-subnet-id "$AKS_APISERVER_SUBNET_ID" \
            --service-cidr "$SERVICE_CIDR" \
            --dns-service-ip "$DNS_SERVICE_IP" \
            --outbound-type userAssignedNATGateway
    else
        az aks create --resource-group "$RG" --name "$CLUSTER" \
            --sku automatic \
            --enable-hosted-system \
            --no-ssh-key \
            --vnet-subnet-id "$AKS_NODE_SUBNET_ID" \
            --service-cidr "$SERVICE_CIDR" \
            --dns-service-ip "$DNS_SERVICE_IP" \
            --outbound-type loadBalancer
    fi
fi

echo "✓ All resources verified/created successfully!"
