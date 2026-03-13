@description('Azure region for all resources')
param location string

@description('Resource tags')
param tags object

@description('Unique resource token')
param resourceToken string

// -----------------------------------------------------------------------
// Virtual Network
// -----------------------------------------------------------------------
// Subnets:
//  - aks-subnet     : AKS nodes (Azure CNI – large /16 for pods)
//  - agc-subnet     : App Gateway for Containers (ALB manages frontends here)
// -----------------------------------------------------------------------

resource vnet 'Microsoft.Network/virtualNetworks@2023-09-01' = {
  name: 'vnet-${resourceToken}'
  location: location
  tags: tags
  properties: {
    addressSpace: {
      addressPrefixes: ['10.0.0.0/8']
    }
    subnets: [
      {
        name: 'aks-subnet'
        properties: {
          addressPrefix: '10.1.0.0/16'
          // Delegate nothing – standard AKS Azure CNI
        }
      }
      {
        name: 'agc-subnet'
        properties: {
          addressPrefix: '10.2.0.0/24'
          // App Gateway for Containers requires a delegated subnet
          delegations: [
            {
              name: 'delegation'
              properties: {
                serviceName: 'Microsoft.ServiceNetworking/trafficControllers'
              }
            }
          ]
        }
      }
    ]
  }
}

// -----------------------------------------------------------------------
// Outputs
// -----------------------------------------------------------------------
output vnetId string       = vnet.id
output vnetName string     = vnet.name
output aksSubnetId string  = vnet.properties.subnets[0].id
output agcSubnetId string  = vnet.properties.subnets[1].id
output agcSubnetName string = vnet.properties.subnets[1].name
