from pydantic_settings import BaseSettings, SettingsConfigDict

# Version of docs/contracts.md this worker implements.
CONTRACT_VERSION = 1


class Settings(BaseSettings):
    """Worker configuration, read from environment variables or a local .env file."""

    model_config = SettingsConfigDict(env_file=".env", extra="ignore")

    anthropic_api_key: str = ""
    supabase_url: str = ""
    supabase_service_key: str = ""
    supabase_jwt_secret: str = ""


settings = Settings()
