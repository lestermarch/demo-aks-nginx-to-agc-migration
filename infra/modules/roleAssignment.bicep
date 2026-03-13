// Generic role assignment module – used to assign roles in a different
// resource group scope than the calling module.

@description('Principal ID to assign the role to')
param principalId string

@description('Full resource ID of the role definition')
param roleDefinitionId string

@description('Principal type (ServicePrincipal, User, Group)')
@allowed(['ServicePrincipal', 'User', 'Group'])
param principalType string = 'ServicePrincipal'

resource roleAssignment 'Microsoft.Authorization/roleAssignments@2022-04-01' = {
  name: guid(resourceGroup().id, principalId, roleDefinitionId)
  properties: {
    principalId: principalId
    roleDefinitionId: roleDefinitionId
    principalType: principalType
  }
}
