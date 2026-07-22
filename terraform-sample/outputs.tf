output "aks_id" {
  value       = azapi_resource.aks.id
  description = "AKS cluster resource ID."
}

output "aks_private_fqdn" {
  value       = try(azapi_resource.aks.output.properties.privateFQDN, null)
  description = "AKS private FQDN."
}