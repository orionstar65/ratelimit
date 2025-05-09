FROM --platform=linux/amd64 golang:1.23.2-alpine AS builder
WORKDIR /ratelimit

ENV GOPROXY=https://proxy.golang.org
COPY go.mod go.sum /ratelimit/
RUN go mod download

COPY src src
COPY script script

RUN CGO_ENABLED=0 GOOS=linux go build -o /go/bin/ratelimit -ldflags="-w -s" -v github.com/envoyproxy/ratelimit/src/service_cmd

FROM --platform=linux/amd64 alpine:3.21.3 AS final

RUN apk update && apk --no-cache add ca-certificates \
  && apk upgrade

# Add pryong group and pryon user so services do not run as root
RUN addgroup -S pryong \
  && adduser -S pryon -G pryong -h /pryon \
  && mkdir -p /ratelimit/config \
  && chmod a+rwx /ratelimit /ratelimit/config

COPY --from=builder /go/bin/ratelimit /bin/ratelimit
USER pryon
