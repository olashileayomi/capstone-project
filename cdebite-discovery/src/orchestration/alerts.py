"""Failure alerts for the CDEBite DAGs: an email per failed task.

Uses Airflow's SMTP notifier with the `smtp_default` connection, which is
set from the AIRFLOW_CONN_SMTP_DEFAULT environment variable (see .env.example).
Tasks retry first; the email goes out only when the last retry has failed.
"""

import os

from airflow.providers.smtp.notifications.smtp import SmtpNotifier

_SUBJECT = "[CDEBite] Airflow task failed: {{ ti.dag_id }}.{{ ti.task_id }}"

_BODY = """
<h3>CDEBite pipeline failure</h3>
<table>
  <tr><td><b>DAG</b></td><td>{{ ti.dag_id }}</td></tr>
  <tr><td><b>Task</b></td>
      <td>{{ ti.task_id }}{% if ti.map_index >= 0 %} [{{ ti.map_index }}]{% endif %}</td></tr>
  <tr><td><b>Run</b></td><td>{{ run_id }}</td></tr>
  <tr><td><b>Try</b></td><td>{{ ti.try_number }}</td></tr>
  <tr><td><b>Error</b></td><td><pre>{{ exception }}</pre></td></tr>
</table>
<p>Open the task log in the Airflow UI for details.</p>
"""


def failure_notifier() -> SmtpNotifier | None:
    """Email notifier for on_failure_callback, or None if no recipient is set."""
    recipient = os.getenv("ALERT_EMAIL_TO")
    if not recipient:
        return None
    return SmtpNotifier(
        from_email=os.getenv("ALERT_EMAIL_FROM", recipient),
        to=[address.strip() for address in recipient.split(",")],
        subject=_SUBJECT,
        html_content=_BODY,
        smtp_conn_id="smtp_default",
    )
