// OpenClaw Azure VM - Infrastructure as Code (Bicep)
//
// Safe, in-place management of the EXISTING hand-built OpenClaw VM. The VM and
// its networking were created with `az vm create` (auto-named NIC), so this
// template references the networking as `existing` and never recreates it. The
// VM is the only managed resource, so a deployment changes only the VM -
// principally `vmSize`. Always preview with `what-if` first (see infra/README.md).
//
// Scope: resource group. Incremental, idempotent. Defaults match the live VM.

@description('Azure region.')
param location string = resourceGroup().location

@description('VM name.')
param vmName string = 'openclaw-vm'

@description('Azure VM size. Choose a size appropriate for your workload.')
param vmSize string = 'Standard_B2s'

@description('Existing OS managed disk size in GiB (must match the live disk).')
param osDiskSizeGb int = 128

@description('Existing OS disk SKU (must match the live disk).')
@allowed([
  'StandardSSD_LRS'
  'Premium_LRS'
  'Standard_LRS'
])
param osDiskSku string = 'StandardSSD_LRS'

@description('Existing NIC name. The live NIC was auto-named by az vm create.')
param nicName string = 'openclaw-vm-nic'

// --- Existing hand-built networking (referenced only, never mutated) ---
resource nic 'Microsoft.Network/networkInterfaces@2023-09-01' existing = {
  name: nicName
}

resource nsg 'Microsoft.Network/networkSecurityGroups@2023-09-01' existing = {
  name: '${vmName}-nsg'
}

resource pip 'Microsoft.Network/publicIPAddresses@2023-09-01' existing = {
  name: '${vmName}-ip'
}

resource vnet 'Microsoft.Network/virtualNetworks@2023-09-01' existing = {
  name: '${vmName}-vnet'
}

// --- Managed VM: the only resource this template mutates ---
// osProfile is intentionally OMITTED: it is immutable post-create and ARM
// rejects re-sending it (PropertyChangeNotAllowed on ssh.publicKeys). On an
// update of an existing VM, ARM preserves the live osProfile. hardwareProfile,
// storageProfile, and networkProfile are matched to the live VM so `what-if`
// reports only the vmSize change.
resource vm 'Microsoft.Compute/virtualMachines@2023-09-01' = {
  name: vmName
  location: location
  identity: {
    type: 'SystemAssigned'
  }
  properties: {
    hardwareProfile: {
      vmSize: vmSize
    }
    storageProfile: {
      imageReference: {
        publisher: 'canonical'
        offer: '0001-com-ubuntu-server-jammy'
        sku: '22_04-lts-gen2'
        version: 'latest'
      }
      osDisk: {
        createOption: 'FromImage'
        diskSizeGB: osDiskSizeGb
        managedDisk: {
          storageAccountType: osDiskSku
        }
      }
    }
    networkProfile: {
      networkInterfaces: [
        {
          id: nic.id
        }
      ]
    }
  }
}

output vmId string = vm.id
output vmSizeApplied string = vm.properties.hardwareProfile.vmSize
output nicId string = nic.id
output nsgId string = nsg.id
output publicIpId string = pip.id
output vnetId string = vnet.id
