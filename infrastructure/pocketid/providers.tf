provider "pocketid" {
  base_url  = "https://id.${var.domain}"
  api_token = var.pocket_id_api_key
}
