FROM golang:1.26-bookworm AS build
WORKDIR /src
COPY go.mod go.sum ./
RUN go mod download
COPY cmd ./cmd
COPY internal ./internal
RUN CGO_ENABLED=0 go build -mod=readonly -trimpath -ldflags="-s -w" -o /foglio ./cmd/foglio

FROM gcr.io/distroless/static-debian12:nonroot
COPY --from=build /foglio /foglio
ENV HTTP_ADDR=:8788
EXPOSE 8788
USER nonroot:nonroot
ENTRYPOINT ["/foglio"]
