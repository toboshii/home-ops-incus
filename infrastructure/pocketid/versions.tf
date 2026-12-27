terraform {
  required_version = ">= 1.11.0"

  required_providers {
    pocketid = {
      source  = "pocket-id/pocketid"
      version = "3.2.0"
    }
  }
}
