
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

# Minimum package versions with security fixes. If one isn't available yet, the build stops at `apk add`.
#   busybox 1.38.0-r13  CVE-2026-38755, CVE-2026-124747, CVE-2025-60876, CVE-2026-38753
#   musl    1.2.6-r9    OVE-20261229-0001
#   openssl 3.5.10-r0   CVE-2026-84785, CVE-2026-84786, CVE-2026-107494, CVE-2026-120666, CVE-2026-121482
#   sqlite  3.55.0-r1   CVE-2026-154739, CVE-2026-154740, CVE-2026-119586
ARG ALPINE_EDGE=https://dl-cdn.alpinelinux.org/alpine/edge/main

# In order: update the packages, check every installed package built from those four sources (including ones not
# named here, such as ssl_client), then remove the Python tools and modules the app doesn't need.
RUN set -eu; \
  apk upgrade --no-cache; \
  apk add --no-cache --upgrade --repository="$ALPINE_EDGE" \
    'busybox>=1.38.0-r13' \
    'libcrypto3>=3.5.10-r0' \
    'libssl3>=3.5.10-r0' \
    'musl-utils>=1.2.6-r9' \
    'musl>=1.2.6-r9' \
    'sqlite-libs>=3.55.0-r1'; \
  for rule in busybox=1.38.0-r13 musl=1.2.6-r9 openssl=3.5.10-r0 sqlite=3.55.0-r1; do \
    source="${rule%%=*}"; minimum="${rule#*=}"; \
    packages="$(apk list --installed 2>/dev/null | grep -F "{$source}" | cut -d' ' -f1)"; \
    [ -n "$packages" ] || { echo "No installed package found for $source"; exit 1; }; \
    echo "$packages" | while IFS= read -r package; do \
      version="$(echo "$package" | sed -E 's/^.*-([^-]+-r[0-9]+)$/\1/')"; \
      case "$(apk version -t "$version" "$minimum")" in \
        '>'|'=') echo "ok: $package" ;; \
        *) echo "$package is older than the fixed version, $minimum"; exit 1 ;; \
      esac; \
    done; \
  done; \
  python -c "import ssl, sqlite3; print(ssl.OPENSSL_VERSION, '| SQLite', sqlite3.sqlite_version)"; \
  python -m pip uninstall -y --quiet pip setuptools wheel || true; \
  PYTHON_MINOR="$(python -c 'import sys; print(f"{sys.version_info.major}.{sys.version_info.minor}")')" \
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
