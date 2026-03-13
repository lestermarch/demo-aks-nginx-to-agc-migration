@description('Azure region for all resources')
param location string

@description('Resource tags')
param tags object

@description('Unique resource token for naming')
param resourceToken string

resource acr 'Microsoft.ContainerRegistry/registries@2023-07-01' = {
  name: 'acr${resourceToken}'
  location: location
  tags: tags
  sku: {
    name: 'Basic'
  }
  properties: {
    adminUserEnabled: false
  }
}

output acrId string       = acr.id
output acrName string     = acr.name
output loginServer string = acr.properties.loginServer
