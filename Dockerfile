FROM python:3.12-slim

WORKDIR /app

ENV PYTHONUNBUFFERED=1 \
    PYTHONDONTWRITEBYTECODE=1 \
    SMART_CHARGE_PORT=8505 \
    EOS_API_URL=http://eos:8503 \
    READ_ONLY_MODE=true

COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt

COPY app.py ./
COPY static ./static

RUN groupadd --gid 1000 appuser && \
    useradd --uid 1000 --gid 1000 --shell /usr/sbin/nologin --create-home appuser && \
    mkdir -p /app/data && \
    chown -R 1000:1000 /app

USER 1000:1000

EXPOSE 8505

CMD ["uvicorn", "app:app", "--host", "0.0.0.0", "--port", "8505", "--proxy-headers", "--forwarded-allow-ips", "*", "--log-level", "warning"]
