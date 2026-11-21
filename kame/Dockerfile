FROM rust:1.100-bookworm AS build
WORKDIR /build
COPY Cargo.toml Cargo.lock ./
COPY src ./src
RUN cargo build --release --locked
FROM debian:bookworm-slim
RUN apt-get update && apt-get install -y --no-install-recommends ca-certificates curl smbclient && rm -rf /var/lib/apt/lists/* && useradd -u 10001 -G users -m kame && mkdir /data /library && chown kame:users /data && chmod 2775 /data
WORKDIR /app
COPY --from=build /build/target/release/kame /usr/local/bin/kame
COPY web ./web
ENV KAME_DATA_DIR=/data KAME_LIBRARY_ROOTS=/library/main KAME_WEB_DIR=/app/web KAME_LISTEN=0.0.0.0:8080
USER kame
EXPOSE 8080
VOLUME ["/data"]
HEALTHCHECK --interval=30s --timeout=5s --start-period=15s --retries=3 CMD curl --fail --silent http://127.0.0.1:8080/api/status || exit 1
CMD ["kame"]
