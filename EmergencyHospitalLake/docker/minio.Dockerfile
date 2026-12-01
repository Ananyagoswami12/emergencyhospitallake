# Builds the official MinIO server from its public release source.
# This keeps the project runnable after prebuilt MinIO Docker Hub images were withdrawn.
FROM golang:1.24-alpine AS build
ARG MINIO_REF=RELEASE.2025-09-07T16-13-09Z
RUN apk add --no-cache ca-certificates git
WORKDIR /src
RUN git clone --depth 1 --branch ${MINIO_REF} https://github.com/minio/minio.git .
RUN CGO_ENABLED=0 go build -trimpath -ldflags="-s -w" -o /out/minio .

FROM alpine:3.21
RUN apk add --no-cache ca-certificates curl
COPY --from=build /out/minio /usr/local/bin/minio
ENTRYPOINT ["minio"]
