FROM python:3.13-slim
WORKDIR /app
ENV PYTHONDONTWRITEBYTECODE=1 PYTHONUNBUFFERED=1
COPY Server/requirements.lock .
RUN pip install --no-cache-dir -r requirements.lock && groupadd -g 10001 medcore && useradd -u 10001 -g medcore -M medcore && install -d -o medcore -g medcore -m 700 /data
COPY Portal/app.py Portal/content.py ./
COPY Portal/templates ./templates
COPY Portal/assets ./assets
USER 10001:10001
EXPOSE 8000
CMD ["gunicorn", "--no-control-socket", "--bind=0.0.0.0:8000", "--workers=2", "--threads=4", "--timeout=60", "app:create_app()"]
