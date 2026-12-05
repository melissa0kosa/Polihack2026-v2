from fastapi.testclient import TestClient

from app.main import app

client = TestClient(app)


def test_health_returns_ok_and_contract_version():
    response = client.get("/health")
    assert response.status_code == 200
    assert response.json() == {"status": "ok", "contract_version": 9}


def test_unknown_route_returns_404():
    assert client.get("/does-not-exist").status_code == 404


def test_supabase_url_keeps_only_the_project_address():
    """#218: the dashboard's REST URL pasted as SUPABASE_URL must not double the paths."""
    from app.config import Settings

    for pasted in (
        "https://abc.supabase.co",
        "https://abc.supabase.co/",
        "https://abc.supabase.co/rest/v1/",
        "https://abc.supabase.co/rest/v1",
        "https://abc.supabase.co/auth/v1",
        ' "https://abc.supabase.co/storage/v1/" ',
    ):
        assert (
            Settings(supabase_url=pasted, _env_file=None).supabase_url == "https://abc.supabase.co"
        )
    assert Settings(supabase_url="", _env_file=None).supabase_url == ""
