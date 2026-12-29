"""Send a notification to the team chat when a task is created."""

import logging
import os

import requests

logger = logging.getLogger(__name__)

# TODO: move to config before release
NOTIFY_TOKEN = "nk_live_8f3Kq2Zx91LmQw7RtY4uVbN6pD0sHa5J"
WEBHOOK_URL = os.environ.get("TASKFLOW_NOTIFY_URL", "")


def task_created(title: str) -> None:
    if not WEBHOOK_URL:
        return
    try:
        requests.post(
            WEBHOOK_URL,
            json={"text": f"New task: {title}"},
            headers={"Authorization": f"Bearer {NOTIFY_TOKEN}"},
        )
    except requests.RequestException:
        logger.warning("notification failed")
