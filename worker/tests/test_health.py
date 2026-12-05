from fastapi.testclient import TestClient

from app.main import app

client = TestClient(app)


def test_health_returns_ok_and_contract_version():
    response = client.get("/health")
    assert response.status_code == 200
    assert response.json() == {"status": "ok", "contract_version": 3}


def test_unknown_route_returns_404():
    assert client.get("/does-not-exist").status_code == 404
