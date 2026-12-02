
# ============================================================
# Stage 1: Build dependencies
# ============================================================

FROM python:3.13-alpine AS build

ENV PIP_DISABLE_PIP_VERSION_CHECK=1

COPY requirements.txt /build/requirements.txt

RUN pip install \
  --no-cache-dir \
  --no-compile \
  --only-binary=:all: \
  --require-hashes \
  --no-deps \
  --target /opt/packages \
  -r /build/requirements.txt



# ============================================================
# Stage 2: Runtime
# ============================================================
FROM python:3.13-alpine

ENV PYTHONDONTWRITEBYTECODE=1 \
  PYTHONUNBUFFERED=1 \
  PYTHONPATH=/opt/packages \
  RCC_HOST=0.0.0.0 \
  RCC_PORT=8000 \
  RCC_DATA_DIR=/data

# Update installed Alpine packages
RUN apk upgrade --no-cache

# Security package updates
ARG ALPINE_EDGE=https://dl-cdn.alpinelinux.org/alpine/edge/main

RUN apk add --no-cache --upgrade --repository="$ALPINE_EDGE" \
  'busybox>=1.38.0-r9' \
  'libcrypto3>=3.5.9-r1' \
  'libssl3>=3.5.9-r1' \
  'musl>=1.2.6-r6' \
  'musl-utils>=1.2.6-r6' \
  'sqlite-libs>=3.54.1-r0' \
  && apk list --installed | grep -E '\{(musl|openssl|sqlite)\}' \
  && if apk list --installed | grep -E '\{(musl|openssl|sqlite)\}' \
  | grep -E -- '-(1\.2\.6-r[0-5]|3\.5\.9-r0|3\.53\.[0-9]+-r[0-9]+) '; then \
  echo "A package above still has a vulnerable version"; exit 1; \
  fi \
  && python -c "import ssl, sqlite3; print(ssl.OPENSSL_VERSION, '| SQLite', sqlite3.sqlite_version)"

# Remove unnecessary Python packaging tools
RUN python -m pip uninstall -y --quiet pip setuptools wheel || true

# Remove unnecessary Python standard library modules
RUN PYTHON_MINOR="$(python -c 'import sys; print(f"{sys.version_info.major}.{sys.version_info.minor}")')" \
  && rm -rf \
  /usr/local/bin/pip* \
  /usr/local/bin/idle* \
  /usr/local/bin/pydoc* \
  /usr/local/bin/2to3* \
  "/usr/local/lib/python${PYTHON_MINOR}/ensurepip" \
  "/usr/local/lib/python${PYTHON_MINOR}/idlelib" \
  "/usr/local/lib/python${PYTHON_MINOR}/lib2to3" \
  "/usr/local/lib/python${PYTHON_MINOR}/tkinter" \
  "/usr/local/lib/python${PYTHON_MINOR}/test" \
  && echo "console:x:10001:10001::/nonexistent:/sbin/nologin" >> /etc/passwd \
  && echo "console:x:10001:" >> /etc/group \
  && mkdir -p /data \
  && chown 10001:10001 /data

# Copy application dependencies and source code
COPY --from=build /opt/packages /opt/packages
COPY app /srv/app

# Apply image hardening
COPY deploy/harden-image.py /tmp/harden-image.py

RUN ["python", "/tmp/harden-image.py"]

# Run as non-root user
USER 10001:10001

WORKDIR /srv

EXPOSE 8000

HEALTHCHECK --interval=30s --timeout=5s --start-period=20s --retries=3 \
  CMD ["python", "-c", "import urllib.request as u; u.urlopen('http://127.0.0.1:8000/healthz', timeout=3)"]

ENTRYPOINT ["python", "-m", "app"]
