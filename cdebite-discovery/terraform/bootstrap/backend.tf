terraform {
  backend "s3" {
    bucket       = "cdebite-tfstate-aa3e39f0-eu-central-1"
    key          = "bootstrap/terraform.tfstate"
    region       = "eu-central-1"
    encrypt      = true
    use_lockfile = true
  }

  required_version = ">= 1.11.0"

  #required_providers {
  #aws = {
  #source  = "hashicorp/aws"
  #version = "~> 6.0"
  #}
  #}
}