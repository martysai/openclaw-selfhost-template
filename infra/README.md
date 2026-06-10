# Infrastructure as Code, Azure Bicep example

This folder shows one conservative pattern: manage an existing Azure VM in place
while referencing its existing network resources. It is useful when you created a
VM manually with `az vm create` and later want a small amount of declarative
control, such as resizing the VM.

## Files

| File | Purpose |
| --- | --- |
| `main.bicep` | References existing NIC/NSG/public-IP/VNet and manages the VM resource |
| `main.bicepparam` | Example parameter file |

## Important assumptions

- Scope is a single Azure resource group.
- Networking resources already exist and are referenced by name.
- `osProfile` is omitted so Azure preserves the existing admin user and SSH
  configuration.
- Always run `what-if` before `deployment create`.

## Validate and preview

```bash
az bicep build --file infra/main.bicep --stdout > /dev/null
az deployment group what-if \
  -g <resource-group> \
  --template-file infra/main.bicep \
  --parameters infra/main.bicepparam
```

## Deploy

```bash
az deployment group create \
  -g <resource-group> \
  --template-file infra/main.bicep \
  --parameters infra/main.bicepparam
```

## GitHub Actions OIDC note

If you add CI that authenticates to Azure from a public repository, bind the
federated credential tightly to your repository and branch/review model. Avoid
allowing untrusted pull requests to assume an Azure identity with more than the
minimum read-only access required.
