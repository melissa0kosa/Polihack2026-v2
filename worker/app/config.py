import re

from pydantic import field_validator
from pydantic_settings import BaseSettings, SettingsConfigDict

# Version of docs/contracts.md this worker implements.
CONTRACT_VERSION = 9


class Settings(BaseSettings):
    """Worker configuration, read from environment variables or a local .env file."""

    model_config = SettingsConfigDict(env_file=".env", extra="ignore")

    anthropic_api_key: str = ""

    # Supabase. Tokens are verified against <SUPABASE_URL>/auth/v1/.well-known/jwks.json
    # (ES256/RS256). SUPABASE_JWT_SECRET is optional, for the local `supabase start` stack only:
    # when set, HS256 tokens signed with it are accepted too. Leave it empty in production.
    supabase_url: str = ""

    @field_validator("supabase_url")
    @classmethod
    def _project_url(cls, value: str) -> str:
        """The project URL only. Supabase's dashboard also shows the REST API URL
        (`…supabase.co/rest/v1/`); a pasted API path would double every address the
        worker builds, so it is cut off here (#218)."""
        value = value.strip().strip('"').strip("'").rstrip("/")
        return re.sub(r"/(rest|auth|storage)/v1$", "", value)

    supabase_service_key: str = ""
    supabase_jwt_secret: str = ""
    # Write concept links (#173) to Supabase. Off until the `concept_links` migration exists.
    sync_concept_links: bool = False

    # Where the worker keeps results, slide images and job records.
    data_dir: str = "data"
    # Keep a copy of data_dir in the private Supabase Storage bucket and fetch missing files
    # back (for hosts whose disk is wiped on restart, like Render's free plan; #218).
    storage_mirror: bool = False
    worker_bucket: str = "worker-files"
    # Lectures processed in parallel. Free-tier model quotas are per minute: keep this low.
    job_workers: int = 2
    # Save AI credits: refuse uploads of lectures that came from Moodle with quota_exceeded,
    # so apps keep them waiting and ask again after pause_retry_minutes. Folder (Teams)
    # lectures, chat and finished results are not affected. Needs Supabase to see the origin.
    pause_moodle: bool = False
    pause_retry_minutes: int = 120

    # Speech-to-text: any OpenAI-compatible /audio/transcriptions endpoint.
    # Groq (free tier, default): https://api.groq.com/openai/v1 + whisper-large-v3-turbo
    # OpenAI (paid):             https://api.openai.com/v1 + whisper-1
    transcription_api_url: str = "https://api.groq.com/openai/v1"
    transcription_api_key: str = ""
    transcription_model: str = "whisper-large-v3-turbo"
    # Providers cap uploads at ~25 MB; 20 min of 24 kbps Opus is ~3.6 MB.
    transcription_chunk_sec: int = 1200

    # --- LLM routing (app/llm) -------------------------------------------------------------
    # free:   every tier on Google Gemini's free tier (demo, costs nothing)
    # claude: fast=Haiku, standard=Sonnet, premium=Opus (paid, prompt caching + batch)
    llm_profile: str = "free"
    # Force one tier for every task (e.g. "premium" for a showcase); empty = route normally.
    force_tier: str = ""

    gemini_api_key: str = ""
    # Lecture search for chat (#72): multilingual embeddings, truncated to this many dims.
    embedding_model: str = "gemini-embedding-001"
    embedding_dims: int = 768
    gemini_fast_model: str = "gemini-3.5-flash-lite"
    # 3.7 flash hung for minutes at a time in December 2026 (#185); 3.5 flash answers.
    gemini_standard_model: str = "gemini-3.5-flash"
    # Same as standard by default (no escalation): Pro models may not be on the free tier.
    gemini_premium_model: str = "gemini-3.5-flash"
    # Per-request time limit, so a silent hang becomes an error (#185).
    gemini_timeout_sec: float = 30.0

    # Claude credentials: ANTHROPIC_API_KEY, or an `ant auth login` profile when empty.
    claude_fast_model: str = "claude-haiku-5-5"
    claude_standard_model: str = "claude-sonnet-5-5"
    claude_premium_model: str = "claude-opus-5-5"

    # Deduplication: identical requests are served from this cache instead of the API.
    llm_cache: bool = True
    llm_cache_dir: str = "data/llm_cache"

    verify_notes: bool = False  # extra model pass; code checks quotes anyway (#112)
    review_questions: bool = False  # extra model pass; code checks quotes anyway (#112)
    # Flashcards and quiz as two calls at the same time instead of one long call (#189).
    parallel_cards: bool = True

    # Optional explicit ffmpeg binary; default is ffmpeg on PATH, else the bundled one.
    ffmpeg_path: str = ""


settings = Settings()
