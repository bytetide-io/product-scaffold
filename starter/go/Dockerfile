FROM golang:1.26.12-bookworm AS builder
WORKDIR /src
COPY go.mod go.sum ./
RUN go mod download
COPY cmd ./cmd
RUN CGO_ENABLED=0 go build -trimpath -o /gateway ./cmd/gateway
RUN CGO_ENABLED=0 go build -trimpath -o /worker ./cmd/worker

FROM scratch AS base
COPY --from=builder /etc/ssl/certs/ca-certificates.crt /etc/ssl/certs/
USER 65532:65532

FROM base AS worker
COPY --from=builder /worker /worker
ENTRYPOINT ["/worker"]

FROM base AS gateway
COPY --from=builder /gateway /gateway
EXPOSE 8080
ENTRYPOINT ["/gateway"]
