"""Entrypoint for running the ZeroDowntime Flask application."""

import os
from app import create_app

app = create_app()

if __name__ == "__main__":
    port = int(os.environ.get("PORT", "5000"))
    # threaded=True lets Flask handle concurrent browser + health-check requests.
    app.run(host="0.0.0.0", port=port, threaded=True)
