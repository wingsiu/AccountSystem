# AccountSystem — production image (API + React static + invoice PDF scripts)
# Target: linux/amd64 (Synology DS1520+)

# ---------- Frontend ----------
FROM node:20-bookworm AS frontend
WORKDIR /web
COPY frontend-web/package.json frontend-web/package-lock.json ./
RUN npm install
COPY frontend-web/ ./
ENV REACT_APP_API_URL=/api/v1
ENV PUBLIC_URL=/
RUN npm run build

# ---------- PDF script deps ----------
FROM node:20-bookworm AS pdfdeps
WORKDIR /scripts
COPY scripts/package.json scripts/package-lock.json* ./
RUN npm install --omit=dev
COPY scripts/ark-invoice-pdf.js scripts/ark-invoice-pdf-fluent.js scripts/invoice-pdf-enhanced.js scripts/pdf-fonts.js ./
# pdfkit needs .otf/.ttf — Noto .ttc collections fail with createSubset
RUN apt-get -q update && apt-get -q install -y --no-install-recommends unzip ca-certificates \
    && rm -rf /var/lib/apt/lists/* \
    && mkdir -p fonts \
    && curl -fsSL -o /tmp/noto-tc.zip \
      "https://github.com/notofonts/noto-cjk/releases/download/Sans2.004/19_NotoSansTC.zip" \
    && unzip -p /tmp/noto-tc.zip NotoSansTC-Regular.otf > fonts/NotoSansTC-Regular.otf \
    && rm /tmp/noto-tc.zip \
    && test -s fonts/NotoSansTC-Regular.otf

# ---------- Swift build ----------
FROM swift:5.10-jammy AS build
RUN export DEBIAN_FRONTEND=noninteractive \
    && apt-get -q update \
    && apt-get -q install -y libssl-dev zlib1g-dev libjemalloc-dev \
    && rm -rf /var/lib/apt/lists/*

WORKDIR /build
COPY backend/Package.swift backend/Package.resolved ./
RUN swift package resolve

COPY backend/Sources ./Sources
COPY backend/Tests ./Tests
RUN mkdir -p Public
COPY --from=frontend /web/build ./Public

RUN swift build -c release --product Run --static-swift-stdlib \
        -Xlinker -ljemalloc \
    && mkdir -p /staging \
    && cp "$(swift build -c release --show-bin-path)/Run" /staging/ \
    && cp -a Public /staging/Public

# ---------- Runtime (Node slim has node binary; avoid apt npm on NAS) ----------
FROM node:20-bookworm-slim
RUN export DEBIAN_FRONTEND=noninteractive \
    && apt-get -q update \
    && apt-get -q install -y --no-install-recommends \
      ca-certificates \
      tzdata \
      libssl3 \
      libjemalloc2 \
      curl \
    && rm -rf /var/lib/apt/lists/*

WORKDIR /app
COPY --from=pdfdeps /scripts /app/scripts
COPY --from=build /staging/Run /app/Run
COPY --from=build /staging/Public /app/Public

ENV TZ=Asia/Hong_Kong
ENV PORT=8080
ENV PATH="/usr/local/bin:${PATH}"
EXPOSE 8080

ENTRYPOINT ["/app/Run"]
CMD ["serve", "--env", "production", "--hostname", "0.0.0.0", "--port", "8080"]
