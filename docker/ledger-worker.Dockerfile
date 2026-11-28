FROM python:3.12-slim AS builder
WORKDIR /build
COPY services/ledger-worker/requirements.txt .
RUN pip install --no-cache-dir --prefix=/install -r requirements.txt

FROM python:3.12-slim
RUN useradd --create-home --uid 10001 appuser
WORKDIR /app
COPY --from=builder /install /usr/local
COPY services/ledger-worker/app ./app
USER 10001
EXPOSE 8001
CMD ["python", "-m", "app.main"]
