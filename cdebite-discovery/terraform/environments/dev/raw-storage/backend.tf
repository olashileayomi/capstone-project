terraform {
  required_version = ">= 1.11.0"

  backend "s3" {
    bucket       = "cdebite-tfstate-aa3e39f0-eu-central-1"
    key          = "dev/raw-storage/terraform.tfstate"
    region       = "eu-central-1"
    encrypt      = true
    use_lockfile = true
  }
}