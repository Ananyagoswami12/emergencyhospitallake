# Builds the official MinIO Client from its public release source.
FROM golang:1.24-alpine AS build
ARG MC_REF=RELEASE.2025-08-13T08-35-41Z
RUN apk add --no-cache ca-certificates git
WORKDIR /src
RUN git clone --depth 1 --branch ${MC_REF} https://github.com/minio/mc.git .
RUN CGO_ENABLED=0 go build -trimpath -ldflags="-s -w" -o /out/mc .

FROM alpine:3.21
RUN apk add --no-cache ca-certificates
COPY --from=build /out/mc /usr/local/bin/mc
ENTRYPOINT ["mc"]
