# A budget alert is the FIRST thing to create in any cloud account.
# It e-mails the billing admins at 50%, 90% and 100% of the monthly amount.
#
# credit_types_treatment = EXCLUDE_ALL_CREDITS is important while you live on
# free credits: otherwise your "cost after credits" stays at 0 and the alert
# never fires - until the credits run out and the real bill arrives.
#
# Note: a budget ALERTS, it does not STOP spending. scripts/gcp/cost-saver.sh
# and scripts/gcp/teardown.sh do that.
resource "google_billing_budget" "lab" {
  count = var.billing_account_id == "" ? 0 : 1

  billing_account = var.billing_account_id
  display_name    = "taskflow-devops-lab"

  budget_filter {
    projects               = ["projects/${data.google_project.this.number}"]
    credit_types_treatment = "EXCLUDE_ALL_CREDITS"
  }

  amount {
    specified_amount {
      units = tostring(var.monthly_budget)
    }
  }

  threshold_rules {
    threshold_percent = 0.5
  }
  threshold_rules {
    threshold_percent = 0.9
  }
  threshold_rules {
    threshold_percent = 1.0
  }
  threshold_rules {
    threshold_percent = 1.0
    spend_basis       = "FORECASTED_SPEND" # warns early if the month is TRENDING over budget
  }

  depends_on = [google_project_service.apis]
}
