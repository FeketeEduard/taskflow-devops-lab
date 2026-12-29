# Simplified: one stage, fewer lines, builds faster on my machine.
FROM python:3.13

WORKDIR /srv

# curl + vim are handy for debugging inside the container
RUN apt-get update && apt-get install -y curl vim

ADD . /srv

RUN pip install -r requirements.txt

EXPOSE 8000

CMD uvicorn app.main:app --host 0.0.0.0 --port 8000
