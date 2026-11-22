FROM python:3.13-slim
WORKDIR /app
ENV PYTHONDONTWRITEBYTECODE=1 PYTHONUNBUFFERED=1
COPY requirements.lock ./
RUN pip install --no-cache-dir -r requirements.lock \
    && groupadd --gid 10001 medcore && useradd --uid 10001 --gid medcore --no-create-home medcore \
    && mkdir /data && chown medcore:medcore /data
COPY account.py portal_account.py google_auth.py community.py automatic_review.py announcements.py private_sync.py private_library.py smtp_delivery.py ./
COPY deploy/preflight.py deploy/backup_sqlite.py ./deploy/
USER 10001:10001
EXPOSE 8000
CMD ["sh", "-c", "python deploy/preflight.py && exec gunicorn --bind 0.0.0.0:8000 --workers 2 --threads 2 --timeout 60 --error-logfile - account:app"]
