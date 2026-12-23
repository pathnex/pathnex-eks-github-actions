# Pathnex EKS with GitHub Actions

This lab runs the Python API, Prometheus and Grafana on EKS in ap-south-1. AWS charges apply. Terraform uses the default VPC, a Spot node group and the cluster name `pathnex-github-staging`.

## Before enabling deployments

1. Use a private GitHub repository. Anyone with artifact access can download saved Terraform plans, which may contain sensitive data. Plans expire after one day.
2. Protect `main`. Create GitHub environments `staging`, `apply` and `destroy`, restrict all three to main, and require reviewers on **apply** and **destroy**. Without these rules the workflow can apply changes without pausing. Confirm your GitHub plan supports these rules before enabling AWS access.
3. Provide a default VPC with available subnets in at least two availability zones and a private versioned S3 bucket. State uses `pathnex/github/staging/terraform.tfstate` with S3 locking.
4. Configure AWS IAM OIDC for `https://token.actions.githubusercontent.com` with audience `sts.amazonaws.com`. For standard GitHub subject claims, restrict the role to these exact subjects, replacing OWNER and REPO with your repository identifiers.

```text
repo:OWNER/REPO:ref:refs/heads/main
repo:OWNER/REPO:environment:staging
repo:OWNER/REPO:environment:apply
repo:OWNER/REPO:environment:destroy
```

Use a dedicated lab account. The role needs state and lock access, EC2 network discovery and security group updates, EKS management, and permissions to manage and pass the lab IAM roles. Use the same role for cluster creation and Kubernetes access. Environment approval gates workflow steps. The main branch can also assume this role for planning, so review changes to workflows and scripts carefully.

## Repository settings

Under Settings → Secrets and variables → Actions, add the following.

| Type | Name | Value |
| --- | --- | --- |
| Variable | AWS_ROLE_ARN | IAM role for GitHub OIDC |
| Variable | TF_STATE_BUCKET | Existing S3 bucket name |
| Variable | TF_STATE_REGION | Optional bucket region, defaults to ap-south-1 |
| Variable | PATHNEX_APP_SOURCE_CIDR | Optional IPv4 network for port 30081 |
| Variable | PATHNEX_GRAFANA_SOURCE_CIDR | Optional IPv4 network for port 30080 |
| Secret | PATHNEX_REGISTRY_USER | GitHub username with package read access |
| Secret | PATHNEX_REGISTRY_TOKEN | Classic PAT with read:packages for Kubernetes pulls |

The build publishes to `ghcr.io/owner/repo/pathnex` using GITHUB_TOKEN. Allow the repository to write the package. NodePort rules default to the VPC CIDR. Keep Grafana private because these endpoints use HTTP.

## Run the lab

Pull requests run unit tests and Helm lint. Unprotected main also runs only checks. From Actions → Pathnex EKS → Run workflow on protected main, choose **identity** to verify the AWS account first.

Push to protected main or choose **deploy** to build the image and plan infrastructure. Review the plan log before approving **apply**. An unchanged plan goes directly to **staging**. Helm deploys the image by digest and installs monitoring.

From a host with cluster access, run the following to find node addresses and the Grafana admin password.

```sh
aws eks update-kubeconfig --region ap-south-1 --name pathnex-github-staging
kubectl get nodes -o wide
kubectl -n pathnex-monitoring get secret pathnex-monitoring-grafana -o jsonpath='{.data.admin-password}' | base64 -d
```

Use a reachable node IP with port 30081 for the API and 30080 for Grafana. The API exposes /healthz and /readyz.

To tear down, choose **destroy**, enter `pathnex-github-staging`, review the destroy plan and approve the destroy environment. Cleanup checks for load balancers and ingresses before removing Helm releases and applying the saved plan. The backend bucket and GitHub resources remain. A later push to protected main can recreate the lab.

## Local checks

```sh
python3 -m unittest discover -s pathnex -v
terraform fmt -check
helm lint deploy/pathnex
```
