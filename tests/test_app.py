"""Unit tests for the ZeroDowntime Flask app."""

from app import create_app


def test_index_default_blue_marker():
    """Root route should render the default BLUE - Version 1 marker."""
    app = create_app()
    client = app.test_client()

    response = client.get("/")
    html = response.get_data(as_text=True)

    assert response.status_code == 200
    assert "BLUE \u2013 Version 1" in html
    assert "theme-blue" in html


def test_index_green_version_marker():
    """Root route should display the GREEN - Version 2 marker when configured."""
    app = create_app({"APP_COLOR": "green", "APP_VERSION": "Version 2"})
    client = app.test_client()

    response = client.get("/")
    html = response.get_data(as_text=True)

    assert response.status_code == 200
    assert "GREEN \u2013 Version 2" in html
    assert "theme-green" in html


def test_health_endpoint_healthy():
    """Health endpoint should return 200 JSON when the app is healthy."""
    app = create_app(
        {"APP_COLOR": "green", "APP_VERSION": "Version 2", "APP_HEALTHY": True}
    )
    client = app.test_client()

    response = client.get("/health")
    data = response.get_json()

    assert response.status_code == 200
    assert data == {
        "status": "healthy",
        "color": "green",
        "version": "Version 2",
        "marker": "GREEN \u2013 Version 2",
    }


def test_health_endpoint_unhealthy_returns_503():
    """Health endpoint should return 503 so deploy health gating blocks traffic switch."""
    app = create_app(
        {"APP_COLOR": "green", "APP_VERSION": "Version 2", "APP_HEALTHY": False}
    )
    client = app.test_client()

    response = client.get("/health")
    data = response.get_json()

    assert response.status_code == 503
    assert data["status"] == "unhealthy"
    assert data["color"] == "green"


def test_invalid_color_defaults_to_blue():
    """Unexpected APP_COLOR values should fall back safely to blue."""
    app = create_app({"APP_COLOR": "purple"})
    client = app.test_client()

    response = client.get("/health")
    data = response.get_json()

    assert response.status_code == 200
    assert data["color"] == "blue"
