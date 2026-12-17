# syntax=docker/dockerfile:1

# Base images are Docker Hardened Images. Pulling them needs a free login:
#   docker login dhi.io
# The tag is for people; the digest is what gets pulled, so builds are repeatable.

# The build stage runs on the builder's own platform and cross-compiles, which
# avoids slow emulation when building amd64 images on an arm64 machine.
FROM --platform=$BUILDPLATFORM dhi.io/golang:1.26-alpine-dev@sha256:0923a2d8f5c9deba10376ff43ab4ba54a5d1248899be409bd67e9e377333573a AS build
WORKDIR /src

# Dependencies change less often than code, so they get their own layer.
COPY go.mod go.sum ./
RUN --mount=type=cache,target=/go/pkg/mod go mod download

COPY *.go ./
ARG TARGETOS TARGETARCH
# CGO_ENABLED=0 gives a static binary: the runtime image has no C library.
RUN --mount=type=cache,target=/go/pkg/mod --mount=type=cache,target=/root/.cache/go-build \
    CGO_ENABLED=0 GOOS=$TARGETOS GOARCH=$TARGETARCH go build -trimpath -ldflags="-s -w" -o /out/hello-api .

FROM dhi.io/static:20250419@sha256:a8b4393a4c9022a9cd165ccb713bb5bb9cd6c847e5e93015c9b37c82cd6ef83c
COPY --from=build /out/hello-api /hello-api
# Numeric, because Kubernetes runAsNonRoot cannot verify a user name.
USER 65532:65532
EXPOSE 8080
# No HEALTHCHECK: the image has no shell or curl, and Kubernetes ignores it.
ENTRYPOINT ["/hello-api"]
