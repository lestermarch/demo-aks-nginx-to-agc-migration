using './main.bicep'

param environmentName = readEnvironmentVariable('AZURE_ENV_NAME', 'contoso-demo')
param location        = readEnvironmentVariable('AZURE_LOCATION', 'australiaeast')

// Override these defaults as needed
// param kubernetesVersion = '1.32'
param nodeVmSize = 'Standard_D4as_v7'
// param nodeCount         = 2
