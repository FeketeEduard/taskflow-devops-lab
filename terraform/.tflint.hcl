# tflint catches mistakes `terraform validate` does not: invalid machine types,
# deprecated syntax, unused variables, missing descriptions...
plugin "terraform" {
  enabled = true
  preset  = "recommended"
}

plugin "google" {
  enabled = true
  version = "0.41.0"
  source  = "github.com/terraform-linters/tflint-ruleset-google"
}
