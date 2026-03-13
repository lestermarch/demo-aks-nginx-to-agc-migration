@description('Azure region for all resources')
param location string

@description('Resource tags')
param tags object

@description('Unique resource token')
param resourceToken string

@description('Kubernetes version')
param kubernetesVersion string

@description('VM size for nodes')
param nodeVmSize string

@description('Initial node count')
param nodeCount int

@description('AKS nodes subnet resource ID')
param aksSubnetId string

@description('Virtual network resource ID (for ALB identity role assignment)')
param vnetId string

@description('Explicit name for the AKS node resource group (MC_ RG). Must be pre-computed so role assignments can be scoped to it at plan time.')
param nodeResourceGroupName string

// -----------------------------------------------------------------------
// Managed identity for the ALB (Application Load Balancer) controller
// This identity needs permissions to manage App Gateway for Containers
// resources on behalf of the controller.
// -----------------------------------------------------------------------
resource albIdentity 'Microsoft.ManagedIdentity/userAssignedIdentities@2023-01-31' = {
  name: 'id-alb-controller-${resourceToken}'
  location: location
  tags: tags
}

// -----------------------------------------------------------------------
// AKS cluster
// Key features required for App Gateway for Containers:
//   - OIDC issuer    : enables workload identity federation
//   - Workload identity: lets the ALB controller pod authenticate as albIdentity
//   - Azure CNI      : required for AGC managed routing
// -----------------------------------------------------------------------
resource aks 'Microsoft.ContainerService/managedClusters@2024-02-01' = {
  name: 'aks-${resourceToken}'
  location: location
  tags: tags
  identity: {
    type: 'SystemAssigned'
  }
  properties: {
    kubernetesVersion: kubernetesVersion
    dnsPrefix: 'aks-${resourceToken}'

    // Pin the node RG name so it is known before deployment starts.
    // This allows main.bicep to scope role assignments to it without
    // needing a runtime property reference (which causes BCP120).
    nodeResourceGroup: nodeResourceGroupName

    // ---- Node pools ----
    agentPoolProfiles: [
      {
        name: 'system'
        mode: 'System'
        count: nodeCount
        vmSize: nodeVmSize
        osType: 'Linux'
        osSKU: 'AzureLinux'
        vnetSubnetID: aksSubnetId
        enableAutoScaling: false
      }
    ]

    // ---- Networking ----
    networkProfile: {
      networkPlugin: 'azure'          // Azure CNI – required for AGC
      networkPluginMode: 'overlay'    // CNI Overlay reduces IP consumption
      loadBalancerSku: 'standard'
    }

    // ---- Security / identity ----
    oidcIssuerProfile: {
      enabled: true                   // Required for workload identity
    }
    securityProfile: {
      workloadIdentity: {
        enabled: true                 // Required for ALB controller pod identity
      }
    }

    // ---- Add-ons ----
    addonProfiles: {}
  }
}

// -----------------------------------------------------------------------
// Role assignment: Network Contributor on the VNet
// Scoped within this module's resource group – no cross-RG scope needed.
// -----------------------------------------------------------------------

// Built-in role: Network Contributor
// Role definition ID: 4d97b98b-1d4f-4787-a291-c67834d212e7
resource networkContributorRoleDefinition 'Microsoft.Authorization/roleDefinitions@2022-04-01' existing = {
  name: '4d97b98b-1d4f-4787-a291-c67834d212e7'
  scope: subscription()
}

resource vnet 'Microsoft.Network/virtualNetworks@2023-09-01' existing = {
  name: last(split(vnetId, '/'))
}

resource albNetworkRoleAssignment 'Microsoft.Authorization/roleAssignments@2022-04-01' = {
  name: guid(vnetId, albIdentity.id, networkContributorRoleDefinition.id)
  scope: vnet
  properties: {
    principalId: albIdentity.properties.principalId
    roleDefinitionId: networkContributorRoleDefinition.id
    principalType: 'ServicePrincipal'
  }
}

// -----------------------------------------------------------------------
// Federated identity credential
// Allows the ALB controller ServiceAccount (azure-alb-system/alb-controller-sa)
// to authenticate as albIdentity via workload identity federation.
// -----------------------------------------------------------------------
resource federatedCredential 'Microsoft.ManagedIdentity/userAssignedIdentities/federatedIdentityCredentials@2023-01-31' = {
  name: 'alb-controller-fedcred'
  parent: albIdentity
  properties: {
    issuer: aks.properties.oidcIssuerProfile.issuerURL
    subject: 'system:serviceaccount:azure-alb-system:alb-controller-sa'
    audiences: ['api://AzureADTokenExchange']
  }
}

// -----------------------------------------------------------------------
// Outputs
// -----------------------------------------------------------------------
output clusterName string             = aks.name
output clusterId string               = aks.id
output nodeResourceGroup string       = aks.properties.nodeResourceGroup
output oidcIssuerUrl string           = aks.properties.oidcIssuerProfile.issuerURL
output albIdentityClientId string     = albIdentity.properties.clientId
output albIdentityResourceId string   = albIdentity.id
output albIdentityPrincipalId string  = albIdentity.properties.principalId
output kubeletIdentityObjectId string = aks.properties.identityProfile.kubeletidentity.objectId
