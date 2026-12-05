from fastapi import APIRouter

from app.config import CONTRACT_VERSION

router = APIRouter()


@router.get("/health")
def health() -> dict:
    """Liveness check (docs/contracts.md section 3.3). No auth."""
    return {"status": "ok", "contract_version": CONTRACT_VERSION}
