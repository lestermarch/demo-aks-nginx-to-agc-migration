targetScope = 'subscription'

@minLength(1)
@maxLength(64)
@description('Name of the environment (used to generate a short unique hash for resources)')
param environmentName string

@minLength(1)
@description('Primary location for all resources')
param location string

@description('Kubernetes version')
param kubernetesVersion string = '1.32'

@description('Node VM size')
param nodeVmSize string = 'Standard_D4s_v5'

@description('Initial node count for the system node pool')
@minValue(1)
@maxValue(10)
param nodeCount int = 2

// Tags applied to all resources
var tags = {
  'azd-env-name': environmentName
  demo: 'aks-nginx-ingress-migration'
}

// Derive a short suffix from the environment name for unique resource names
var resourceToken = toLower(uniqueString(subscription().id, environmentName, location))

// Pre-compute the AKS node resource group name.
// Pinning this value (instead of letting AKS generate it) means the name is
// known at plan time, which allows us to scope role assignments to it without
// hitting BCP120 ("value cannot be calculated at the start of the deployment").
var nodeResourceGroupName = 'aks-nodes-${resourceToken}'

// Resource group
resource rg 'Microsoft.Resources/resourceGroups@2022-09-01' = {
  name: 'rg-${environmentName}'
  location: location
  tags: tags
}

// Networking
module network 'modules/network.bicep' = {
  name: 'network'
  scope: rg
  params: {
    location: location
    tags: tags
    resourceToken: resourceToken
  }
}

// AKS cluster
module aks 'modules/aks.bicep' = {
  name: 'aks'
  scope: rg
  params: {
    location: location
    tags: tags
    resourceToken: resourceToken
    kubernetesVersion: kubernetesVersion
    nodeVmSize: nodeVmSize
    nodeCount: nodeCount
    aksSubnetId: network.outputs.aksSubnetId
    vnetId: network.outputs.vnetId
    nodeResourceGroupName: nodeResourceGroupName
  }
}

// Azure Container Registry
module acr 'modules/acr.bicep' = {
  name: 'acr'
  scope: rg
  params: {
    location: location
    tags: tags
    resourceToken: resourceToken
  }
}

// AcrPull: allow the AKS kubelet identity to pull images without imagePullSecrets
// Scoped to the same RG as the ACR so roleAssignment.bicep can compute the GUID
// from resourceGroup().id (resolvable within the module's scope).
module acrPullRoleAssignment 'modules/roleAssignment.bicep' = {
  name: 'acr-pull-${resourceToken}'
  scope: rg
  params: {
    principalId: aks.outputs.kubeletIdentityObjectId
    roleDefinitionId: subscriptionResourceId('Microsoft.Authorization/roleDefinitions', '7f951dda-4ed3-4680-a7ca-43fe172d538d')
    principalType: 'ServicePrincipal'
  }
}

// -----------------------------------------------------------------------
// Cross-RG role assignment: AppGw for Containers Configuration Manager
// on the AKS node resource group (MC_ RG).
//
// This must live in main.bicep (subscription scope) because the target RG
// is a different resource group from where the AKS module is deployed.
// We use the pre-computed nodeResourceGroupName so the scope is resolvable
// at plan time (avoids BCP120).
//
// Built-in role: AppGw for Containers Configuration Manager
// Role definition ID: fbc52c3f-28ad-4303-a892-8a056630b8f1
// -----------------------------------------------------------------------
module albAgcRoleAssignment 'modules/roleAssignment.bicep' = {
  name: 'alb-agc-role-${resourceToken}'
  scope: resourceGroup(nodeResourceGroupName)
  params: {
    principalId: aks.outputs.albIdentityPrincipalId
    roleDefinitionId: subscriptionResourceId('Microsoft.Authorization/roleDefinitions', 'fbc52c3f-28ad-4303-a892-8a056630b8f1')
    principalType: 'ServicePrincipal'
  }
}

// -----------------------------------------------------------------------
// Outputs consumed by azd and the step scripts
// -----------------------------------------------------------------------
@description('Resource group name')
output AZURE_RESOURCE_GROUP string = rg.name

@description('AKS cluster name')
output AZURE_AKS_CLUSTER_NAME string = aks.outputs.clusterName

@description('Azure region')
output AZURE_LOCATION string = location

@description('ALB controller managed identity client ID')
output ALB_IDENTITY_CLIENT_ID string = aks.outputs.albIdentityClientId

@description('ALB controller managed identity resource ID')
output ALB_IDENTITY_RESOURCE_ID string = aks.outputs.albIdentityResourceId

@description('AKS node resource group (MC_ resource group)')
output AKS_NODE_RESOURCE_GROUP string = nodeResourceGroupName

@description('Virtual network name')
output VNET_NAME string = network.outputs.vnetName

@description('App Gateway for Containers subnet name')
output AGC_SUBNET_NAME string = network.outputs.agcSubnetName

@description('Azure Container Registry login server')
output AZURE_CONTAINER_REGISTRY_ENDPOINT string = acr.outputs.loginServer
