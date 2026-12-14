FROM golang:1.25-alpine AS builder

WORKDIR /src

COPY go.mod go.sum ./
RUN go mod download

COPY . .

RUN CGO_ENABLED=0 GOOS=linux go build \
    -trimpath \
    -ldflags="-s -w" \
    -o /app/server \
    .

FROM alpine:3.22

RUN apk --no-cache add ca-certificates tzdata && \
    addgroup -S app && \
    adduser -S -G app app

WORKDIR /app

COPY --from=builder /app/server ./server

USER app

EXPOSE 8080

ENTRYPOINT ["./server"]
