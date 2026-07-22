variable "resource_group_name" {
  description = "Resource group where AKS and network resources are created."
  type        = string
}

variable "location" {
  description = "Azure location for all resources."
  type        = string
}

variable "name_prefix" {
  description = "Prefix used to name resources."
  type        = string
}

variable "tags" {
  description = "Tags applied to resources."
  type        = map(string)
  default     = {}
}

variable "aks_admin_group_object_ids" {
  description = "Microsoft Entra group object IDs that will have AKS cluster-admin rights."
  type        = list(string)
}

variable "vnet_address_space" {
  description = "Address space for the AKS VNet."
  type        = list(string)
  default     = ["10.210.0.0/16"]
}

variable "subnet_aks_api_address_prefixes" {
  description = "Address prefixes for AKS API subnet."
  type        = list(string)
  default     = ["10.210.0.0/28"]
}

variable "subnet_aks_nodes_address_prefixes" {
  description = "Address prefixes for AKS nodes subnet."
  type        = list(string)
  default     = ["10.210.1.0/24"]
}

variable "subnet_aks_system_address_prefixes" {
  description = "Address prefixes for AKS system subnet."
  type        = list(string)
  default     = ["10.210.0.64/26"]
}

variable "subnet_aks_pods_address_prefixes" {
  description = "Address prefixes for AKS pod CIDR."
  type        = list(string)
  default     = ["10.212.0.0/16"]
}