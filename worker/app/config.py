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

    # Speech-to-text: any OpenAI-compatible /audio/transcriptions endpoint.
    # OpenAI: https://api.openai.com/v1 + whisper-1
    # Groq:   https://api.groq.com/openai/v1 + whisper-large-v3-turbo
    transcription_api_url: str = "https://api.openai.com/v1"
    transcription_api_key: str = ""
    transcription_model: str = "whisper-1"
    # Providers cap uploads at ~25 MB; 20 min of 24 kbps Opus is ~3.6 MB.
    transcription_chunk_sec: int = 1200

    # Claude. Credentials: ANTHROPIC_API_KEY, or an `ant auth login` profile when empty.
    notes_model: str = "claude-opus-5-5"
    notes_effort: str = "medium"  # low | medium | high | xhigh | max
    verify_notes: bool = True
    verify_model: str = "claude-opus-5-5"
    cards_model: str = "claude-opus-5-5"
    cards_effort: str = "medium"
    review_questions: bool = True

    # Optional explicit ffmpeg binary; default is ffmpeg on PATH, else the bundled one.
    ffmpeg_path: str = ""


settings = Settings()
