# Lets coding agents debug without seeing secrets in configuration; authorization.star sets what it can do.
resource "incus_certificate" "agent" {
  name        = "agent"
  certificate = file("agent.crt")
  restricted  = true
  projects    = ["default", incus_project.homelab.name]

  # Without the scriptlet, this certificate sees secrets in configuration.
  depends_on = [incus_server.acme]
}
