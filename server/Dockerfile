# Build from repository root:
#   docker build -f server/Dockerfile -t udharbook-server .
FROM dart:3.13.3 AS build

# Resolve app dependencies.
WORKDIR /app
COPY server/pubspec.* ./
RUN dart pub get --enforce-lockfile

# Copy server source, SQL migrations, and OpenAPI spec, then AOT-compile.
COPY server/bin/ ./bin/
COPY server/lib/ ./lib/
COPY server/analysis_options.yaml ./
COPY docs/openapi.yaml ./docs/openapi.yaml
RUN dart build cli --target bin/server.dart -o output

# Build minimal serving image from AOT-compiled `/server`
# and the pre-built AOT-runtime in the `/runtime/` directory of the base image.
FROM scratch
WORKDIR /app
COPY --from=build /runtime/ /
COPY --from=build /etc/ssl/certs/ca-certificates.crt /etc/ssl/certs/ca-certificates.crt
COPY --from=build /app/output/bundle/ /app/
COPY --from=build /app/lib/db/migrations/ /app/lib/db/migrations/
COPY --from=build /app/docs/openapi.yaml /app/docs/openapi.yaml

ENV SSL_CERT_FILE=/etc/ssl/certs/ca-certificates.crt

# Start server.
EXPOSE 8080
CMD ["/app/bin/server"]
