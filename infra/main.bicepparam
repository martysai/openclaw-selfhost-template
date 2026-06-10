using './main.bicep'

// Parameters for `what-if` / deployment against the EXISTING OpenClaw VM.
// Networking is referenced as `existing`; osProfile is preserved by ARM. Only
// the VM (vmSize) is managed, so a deployment performs an in-place resize.

param location = 'eastus'  // change to your Azure region
param vmName = 'openclaw-vm'
param vmSize = 'Standard_B2s'   // change to your preferred VM size
param osDiskSizeGb = 128
param osDiskSku = 'StandardSSD_LRS'
param nicName = 'openclaw-vm-nic'  // change to your existing NIC name
