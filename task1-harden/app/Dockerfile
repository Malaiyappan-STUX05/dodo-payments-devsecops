# syntax=docker/dockerfile:1
# ---------------------------------------------------------------------------
# Multi-stage build.
#   * Builder installs deps into a venv so the final image carries no build
#     toolchain / pip cache.
#   * Final stage is a slim, current base (starter used EOL python:3.6-slim)
#     and runs as an unprivileged, numeric UID so the Pod can enforce
#     runAsNonRoot without relying on image metadata.
# ---------------------------------------------------------------------------
FROM python:3.12-slim AS builder
WORKDIR /build
ENV PIP_NO_CACHE_DIR=1 PIP_DISABLE_PIP_VERSION_CHECK=1
RUN python -m venv /opt/venv
ENV PATH="/opt/venv/bin:$PATH"
COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt

FROM python:3.12-slim AS final
# Drop into an unprivileged user. Numeric UID so Kubernetes runAsNonRoot works
# even without the passwd entry.
RUN useradd --uid 10001 --no-create-home --shell /usr/sbin/nologin appuser
ENV PATH="/opt/venv/bin:$PATH" \
    PYTHONUNBUFFERED=1 \
    PYTHONDONTWRITEBYTECODE=1
COPY --from=builder /opt/venv /opt/venv
WORKDIR /app
COPY app.py .

USER 10001:10001
EXPOSE 8080

# gunicorn: production WSGI server, 2 workers, bind to all interfaces inside
# the Pod network namespace. tmp dir points at an emptyDir so the container
# root filesystem can stay read-only.
ENV TMPDIR=/tmp
CMD ["gunicorn", "--bind", "0.0.0.0:8080", "--workers", "2", \
     "--worker-tmp-dir", "/tmp", "--access-logfile", "-", "app:app"]
