# Build stage
FROM swift:6.3.3-noble AS build
RUN apt-get update && apt-get install -y --no-install-recommends zlib1g-dev && \
    rm -rf /var/lib/apt/lists/*
WORKDIR /app
COPY Package.* ./
# .build lives in a build cache, not in a layer: a source change recompiles the app's
# files only, not every dependency (FRICTIONS #21). The binary is copied out below.
RUN --mount=type=cache,target=/app/.build swift package resolve
COPY . .
RUN --mount=type=cache,target=/app/.build swift build -c release --product Vigie && \
    mkdir -p /release/Public /release/Sources/Migrations && \
    cp "$(swift build -c release --show-bin-path)/Vigie" /release/app && \
    cp -a Public/. /release/Public/ && \
    if [ -d Sources/Migrations ]; then cp -a Sources/Migrations/. /release/Sources/Migrations/; fi

# Runtime stage
FROM swift:6.3.3-noble-slim
# ca-certificates: the monitor's pings to https:// URLs verify the site's certificate.
RUN apt-get update && apt-get install -y --no-install-recommends zlib1g ca-certificates && \
    rm -rf /var/lib/apt/lists/*
WORKDIR /app
COPY --from=build /release/ /app/
EXPOSE 8080
ENV ROOST_HOST=0.0.0.0
ENV ROOST_PORT=8080
ENV ROOST_ENV=prod
ENTRYPOINT ["/app/app"]