# Each alert means someone should act now, and says what to do. Tune the limits to the
# targets in docs/plan.md. An alert nobody acts on should be changed or removed.
resource "google_monitoring_notification_channel" "email" {
  project      = var.project_id
  display_name = "${var.name} alerts"
  type         = "email"
  labels       = { email_address = var.alert_email }
}

locals {
  api_requests = join(" AND ", [
    "resource.type = \"cloud_run_revision\"",
    "resource.labels.service_name = \"${google_cloud_run_v2_service.api.name}\"",
  ])
  worker_logs = join(" AND ", [
    "resource.type = \"cloud_run_worker_pool\"",
    "resource.labels.worker_pool_name = \"${google_cloud_run_v2_worker_pool.worker.name}\"",
  ])
}

resource "google_monitoring_uptime_check_config" "api" {
  project      = var.project_id
  display_name = "${var.name} API"
  timeout      = "10s"
  period       = "60s"
  http_check {
    path         = "/"
    port         = 443
    use_ssl      = true
    validate_ssl = true
  }
  monitored_resource {
    type = "uptime_url"
    labels = {
      project_id = var.project_id
      host       = trimprefix(google_cloud_run_v2_service.api.uri, "https://")
    }
  }
}

resource "google_monitoring_alert_policy" "api_down" {
  project               = var.project_id
  display_name          = "${var.name}: API is down"
  combiner              = "OR"
  notification_channels = [google_monitoring_notification_channel.email.id]
  documentation {
    content = "The API does not answer from outside. Check the latest revision of ${google_cloud_run_v2_service.api.name} and whether the database is running. If a deployment caused it, deploy the previous images."
  }
  conditions {
    display_name = "Checks from several places fail"
    condition_threshold {
      filter          = "resource.type = \"uptime_url\" AND metric.type = \"monitoring.googleapis.com/uptime_check/check_passed\" AND metric.labels.check_id = \"${google_monitoring_uptime_check_config.api.uptime_check_id}\""
      comparison      = "COMPARISON_GT"
      threshold_value = 1
      duration        = "120s"
      aggregations {
        alignment_period     = "120s"
        per_series_aligner   = "ALIGN_NEXT_OLDER"
        cross_series_reducer = "REDUCE_COUNT_FALSE"
        group_by_fields      = ["resource.label.host"]
      }
    }
  }
}

resource "google_monitoring_alert_policy" "api_errors" {
  project               = var.project_id
  display_name          = "${var.name}: API requests fail"
  combiner              = "OR"
  notification_channels = [google_monitoring_notification_channel.email.id]
  documentation {
    content = "More than 2% of API requests fail on our side. Open the logs of ${google_cloud_run_v2_service.api.name} for the failing path, then the database logs for the same minute."
  }
  conditions {
    display_name = "Share of 5xx answers"
    condition_threshold {
      filter             = "${local.api_requests} AND metric.type = \"run.googleapis.com/request_count\" AND metric.labels.response_code_class = \"5xx\""
      denominator_filter = "${local.api_requests} AND metric.type = \"run.googleapis.com/request_count\""
      comparison         = "COMPARISON_GT"
      threshold_value    = 0.02
      duration           = "300s"
      aggregations {
        alignment_period     = "300s"
        per_series_aligner   = "ALIGN_RATE"
        cross_series_reducer = "REDUCE_SUM"
      }
      denominator_aggregations {
        alignment_period     = "300s"
        per_series_aligner   = "ALIGN_RATE"
        cross_series_reducer = "REDUCE_SUM"
      }
    }
  }
}

resource "google_monitoring_alert_policy" "api_slow" {
  project               = var.project_id
  display_name          = "${var.name}: API is slow"
  combiner              = "OR"
  notification_channels = [google_monitoring_notification_channel.email.id]
  documentation {
    content = "One in twenty API requests takes over a second. Open Query Insights for ${google_sql_database_instance.main.name} and look for a query that grew or waits for a lock."
  }
  conditions {
    display_name = "95th percentile latency"
    condition_threshold {
      filter          = "${local.api_requests} AND metric.type = \"run.googleapis.com/request_latencies\""
      comparison      = "COMPARISON_GT"
      threshold_value = 1000
      duration        = "300s"
      aggregations {
        alignment_period     = "300s"
        per_series_aligner   = "ALIGN_DELTA"
        cross_series_reducer = "REDUCE_PERCENTILE_95"
      }
    }
  }
}

resource "google_monitoring_alert_policy" "database_busy" {
  project               = var.project_id
  display_name          = "${var.name}: database is overloaded"
  combiner              = "OR"
  notification_channels = [google_monitoring_notification_channel.email.id]
  documentation {
    content = "The database has little processor time or memory left. Look for an expensive query in Query Insights first. Raise database_tier if the load is real."
  }
  dynamic "conditions" {
    for_each = { cpu = "Processor", memory = "Memory" }
    content {
      display_name = "${conditions.value} above 90%"
      condition_threshold {
        filter          = "resource.type = \"cloudsql_database\" AND resource.labels.database_id = \"${var.project_id}:${google_sql_database_instance.main.name}\" AND metric.type = \"cloudsql.googleapis.com/database/${conditions.key}/utilization\""
        comparison      = "COMPARISON_GT"
        threshold_value = 0.9
        duration        = "600s"
        aggregations {
          alignment_period   = "60s"
          per_series_aligner = "ALIGN_MEAN"
        }
      }
    }
  }
}

# The worker logs the queue every minute. PostgreSQL does the counting.
resource "google_monitoring_alert_policy" "jobs" {
  project               = var.project_id
  display_name          = "${var.name}: background jobs fail or wait"
  combiner              = "OR"
  notification_channels = [google_monitoring_notification_channel.email.id]
  documentation {
    content = "A background job failed for good, or one has waited over 15 minutes since it was due. If metrics.paused is true, someone turned a kind of job off in app.feature. Otherwise find the job's kind and status in the worker log. If it calls another service, compare with that service's records before running it again."
  }
  conditions {
    display_name = "Failed recently, or waiting too long"
    condition_matched_log {
      filter = "${local.worker_logs} AND jsonPayload.msg = \"queue\" AND (jsonPayload.metrics.recently_failed > 0 OR jsonPayload.metrics.oldest_seconds > 900)"
    }
  }
  alert_strategy {
    notification_rate_limit {
      period = "3600s"
    }
    auto_close = "86400s"
  }
}

resource "google_logging_metric" "worker_reports" {
  project = var.project_id
  name    = "${var.name}-worker-reports"
  filter  = "${local.worker_logs} AND jsonPayload.msg = \"queue\""
  metric_descriptor {
    metric_kind = "DELTA"
    value_type  = "INT64"
  }
}

resource "google_monitoring_alert_policy" "worker_silent" {
  project               = var.project_id
  display_name          = "${var.name}: worker has stopped"
  combiner              = "OR"
  notification_channels = [google_monitoring_notification_channel.email.id]
  documentation {
    content = "The worker has not reported for 10 minutes, so no background jobs run. Nothing is lost, because they stay queued. Check that ${google_cloud_run_v2_worker_pool.worker.name} runs and can reach the database."
  }
  conditions {
    display_name = "No report from the worker"
    condition_absent {
      filter   = "resource.type = \"cloud_run_worker_pool\" AND metric.type = \"logging.googleapis.com/user/${google_logging_metric.worker_reports.name}\""
      duration = "600s"
      aggregations {
        alignment_period     = "60s"
        per_series_aligner   = "ALIGN_COUNT"
        cross_series_reducer = "REDUCE_SUM"
      }
    }
  }
}
