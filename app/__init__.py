"""Flask application factory for ZeroDowntime Blue-Green deployments."""

import os
import socket
from flask import Flask, jsonify, render_template


def _parse_bool(value: str) -> bool:
    """Convert common truthy strings from environment variables to bool."""
    return str(value).strip().lower() in {"1", "true", "yes", "on"}


def create_app(test_config: dict | None = None) -> Flask:
    """Create and configure the Flask app with color, version, and health state."""
    app = Flask(__name__)

    # Read deployment metadata from environment variables so the same Docker image
    # can run as either the Blue or Green environment.
    raw_color = os.environ.get("APP_COLOR", "blue").strip().lower()
    color = raw_color if raw_color in {"blue", "green"} else "blue"
    version = os.environ.get("APP_VERSION", "Version 1").strip() or "Version 1"
    healthy = _parse_bool(os.environ.get("APP_HEALTHY", "true"))

    app.config.update(
        APP_COLOR=color,
        APP_VERSION=version,
        APP_HEALTHY=healthy,
    )

    if test_config:
        app.config.update(test_config)
        # Re-normalize color if overridden in tests.
        cfg_color = str(app.config["APP_COLOR"]).strip().lower()
        app.config["APP_COLOR"] = cfg_color if cfg_color in {"blue", "green"} else "blue"

    def _marker() -> str:
        return f"{app.config['APP_COLOR'].upper()} \u2013 {app.config['APP_VERSION']}"

    @app.get("/")
    def index():
        """Render the landing page with a clear visual color and version marker."""
        return render_template(
            "index.html",
            color=app.config["APP_COLOR"],
            version=app.config["APP_VERSION"],
            marker=_marker(),
            healthy=app.config["APP_HEALTHY"],
            hostname=socket.gethostname(),
        )

    @app.get("/health")
    def health():
        """Health endpoint gated by Nginx/deploy script before switching traffic."""
        is_healthy = bool(app.config["APP_HEALTHY"])
        payload = {
            "status": "healthy" if is_healthy else "unhealthy",
            "color": app.config["APP_COLOR"],
            "version": app.config["APP_VERSION"],
            "marker": _marker(),
        }
        return jsonify(payload), (200 if is_healthy else 503)

    return app
