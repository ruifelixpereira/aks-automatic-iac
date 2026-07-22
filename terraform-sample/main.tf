data "azurerm_resource_group" "main" {
  name = var.resource_group_name
}

resource "azapi_resource" "aks" {
  type      = "Microsoft.ContainerService/managedClusters@2026-04-01"
  name      = local.aks_name
  parent_id = data.azurerm_resource_group.main.id
  location  = var.location
  tags      = var.tags

  identity {
    type         = "UserAssigned"
    identity_ids = [azurerm_user_assigned_identity.aks.id]
  }

  body = {
    sku = {
      name = "Automatic"
      tier = "Standard"
    }
    properties = {
      dnsPrefix            = local.aks_name
      nodeResourceGroup    = local.aks_node_resource_group
      enableRBAC           = true
      disableLocalAccounts = true

      aadProfile = {
        managed             = true
        enableAzureRBAC     = true
        adminGroupObjectIDs = var.aks_admin_group_object_ids
      }

      apiServerAccessProfile = {
        enablePrivateCluster           = true
        privateDNSZone                 = azurerm_private_dns_zone.aks.id
        enablePrivateClusterPublicFQDN = false
        enableVnetIntegration          = true
        subnetId                       = azurerm_subnet.aks_api.id
      }

      hostedSystemProfile = {
        systemNodeSubnetID = azurerm_subnet.aks_system.id
        nodeSubnetID       = azurerm_subnet.aks_nodes.id
      }

      addonProfiles = {
        azureKeyvaultSecretsProvider = {
          enabled = true
          config = {
            enableSecretRotation = "true"
            rotationPollInterval = "2m"
          }
        }
      }

      identityProfile = {
        kubeletidentity = {
          resourceId = azurerm_user_assigned_identity.kubelet.id
          clientId   = azurerm_user_assigned_identity.kubelet.client_id
          objectId   = azurerm_user_assigned_identity.kubelet.principal_id
        }
      }

      networkProfile = {
        networkPlugin     = "azure"
        networkPluginMode = "overlay" # Azure CNI Overlay (required for NAP)
        networkPolicy     = "cilium"
        networkDataplane  = "cilium"
        podCidr           = var.subnet_aks_pods_address_prefixes[0]
        serviceCidr       = "10.211.75.0/26"
        dnsServiceIP      = "10.211.75.40"
        loadBalancerSku   = "standard"
        outboundType      = "userAssignedNATGateway"
      }
    }
  }

  response_export_values = [
    "properties.fqdn",
    "properties.privateFQDN",
    "properties.nodeResourceGroup",
    "identity.principalId",
  ]

  # AKS Automatic / NAP mutate these server-side; let the platform own them.
  # NOTE: Do NOT ignore body.properties.agentPoolProfiles wholesale - AKS API normalises
  # vnetSubnetID to "" in GET responses, so the state would store "" and subsequent PUTs
  # would fail with EmptySubnetError. Ignore only the properties AKS actually mutates.
  lifecycle {
    ignore_changes = [
      body.properties.agentPoolProfiles[0].count,
      body.properties.agentPoolProfiles[0].currentOrchestratorVersion,
      body.properties.agentPoolProfiles[0].nodeImageVersion,
      body.properties.agentPoolProfiles[0].provisioningState,
      body.properties.agentPoolProfiles[0].powerState,
      body.properties.kubernetesVersion,
      body.properties.networkProfile,
    ]
  }

  depends_on = [
    azurerm_private_dns_zone_virtual_network_link.aks,
    azurerm_role_assignment.aks_vnet_network_contributor,
    azurerm_role_assignment.aks_subnet_network_contributor,
    azurerm_role_assignment.aks_private_dns_contributor,
    azurerm_role_assignment.aks_kubelet_identity_operator,
    azurerm_nat_gateway_public_ip_association.aks,
    azurerm_subnet_nat_gateway_association.aks_nodes,
    azurerm_subnet_nat_gateway_association.aks_system,
  ]
}
