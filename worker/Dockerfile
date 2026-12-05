# Sparq worker image (issue #218). Runs on any Docker host; sized for Render's free tier
# (512 MB RAM). ffmpeg comes from the imageio-ffmpeg wheel, so no system package is needed.
#
# Slide images for PowerPoint lectures need LibreOffice (~500 MB more disk, more memory):
#   docker build --build-arg WITH_LIBREOFFICE=1 -t sparq-worker worker
# Without it, PowerPoint citations show the quote but no slide picture (PDFs always have one).
FROM python:3.12-slim

ARG WITH_LIBREOFFICE=0
RUN if [ "$WITH_LIBREOFFICE" = "1" ]; then \
      apt-get update \
      && apt-get install -y --no-install-recommends libreoffice-impress fonts-dejavu \
      && rm -rf /var/lib/apt/lists/*; \
    fi

ENV PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1 \
    PIP_NO_CACHE_DIR=1 \
    DATA_DIR=/data \
    LLM_CACHE_DIR=/data/llm_cache

WORKDIR /app
COPY requirements.txt .
RUN pip install -r requirements.txt

COPY app ./app

# Run as a normal user, never root.
RUN useradd --create-home --uid 10001 worker && mkdir -p /data && chown worker /data
USER worker

EXPOSE 8000
HEALTHCHECK --interval=30s --timeout=5s --start-period=20s \
  CMD python -c "import os,urllib.request; urllib.request.urlopen(f'http://127.0.0.1:{os.environ.get(\"PORT\",\"8000\")}/health', timeout=4)"

# Hosts like Render set PORT; locally it is 8000. One process: the job queue lives in it.
CMD ["sh", "-c", "exec uvicorn app.main:app --host 0.0.0.0 --port ${PORT:-8000} --proxy-headers"]
