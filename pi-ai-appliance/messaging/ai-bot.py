#!/usr/bin/python3
import json
import socket
import time
import urllib.error
import urllib.request

IRC_HOST = "127.0.0.1"
IRC_PORT = 6667
NICK = "piai"
CHANNEL = "#pi-ai"
MAX_INPUT = 500

def llama(prompt):
    payload = json.dumps({
        "model": "local",
        "messages": [{"role": "user", "content": prompt[:MAX_INPUT]}],
        "stream": False,
        "max_tokens": 160,
        "temperature": 0.7,
    }).encode("utf-8")
    req = urllib.request.Request(
        "http://127.0.0.1:8080/v1/chat/completions",
        data=payload,
        headers={"Content-Type": "application/json"},
        method="POST",
    )
    with urllib.request.urlopen(req, timeout=90) as response:
        data = json.loads(response.read())
    return data["choices"][0]["message"]["content"][:1000]

sock = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
sock.settimeout(30)
sock.connect((IRC_HOST, IRC_PORT))
sock.sendall(("NICK " + NICK + "\r\n").encode("ascii"))
sock.sendall(("USER piai 0 * :Pi-AI offline bot\r\n").encode("ascii"))
sock.sendall(("JOIN " + CHANNEL + "\r\n").encode("ascii"))
buffer = ""
while True:
    try:
        chunk = sock.recv(4096).decode("utf-8", "replace")
        if not chunk:
            time.sleep(2)
            sock.close()
            sock = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
            sock.connect((IRC_HOST, IRC_PORT))
            sock.sendall(("NICK " + NICK + "\r\n").encode("ascii"))
            sock.sendall(("USER piai 0 * :Pi-AI offline bot\r\n").encode("ascii"))
            sock.sendall(("JOIN " + CHANNEL + "\r\n").encode("ascii"))
            continue
        buffer += chunk
        while "\r\n" in buffer:
            line, buffer = buffer.split("\r\n", 1)
            if line.startswith("PING"):
                sock.sendall(("PONG " + line.split(" ", 1)[1] + "\r\n").encode("ascii"))
                continue
            if " PRIVMSG " not in line or " :" not in line:
                continue
            prefix, rest = line.split(" PRIVMSG ", 1)
            target_and_text = rest.split(" :", 1)
            if len(target_and_text) != 2:
                continue
            target, text = target_and_text
            if target != CHANNEL or not text.strip().lower().startswith("!ai "):
                continue
            prompt = text.strip()[4:].strip()[:MAX_INPUT]
            if not prompt:
                continue
            try:
                answer = llama(prompt).replace("\r", " ").replace("\n", " ")
                sock.sendall(("PRIVMSG " + CHANNEL + " :" + answer + "\r\n").encode("utf-8"))
            except (urllib.error.URLError, TimeoutError, KeyError, json.JSONDecodeError):
                sock.sendall(("PRIVMSG " + CHANNEL + " :AI service is unavailable.\r\n").encode("ascii"))
    except (socket.timeout, ConnectionResetError, BrokenPipeError, OSError):
        time.sleep(3)
