"""Answers like a phone that waits for a connection, so that the app has something to find. See Beacon.kt."""
import json
import socket

talk = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
talk.bind(("", 45892))
while True:
    question, who = talk.recvfrom(64)
    if question == b"HOTSPOT-DROP? 1":
        print("asked", flush=True)
        talk.sendto(json.dumps({"app": "hotspot-drop", "name": "Test phone", "port": 8080, "link": "test"}).encode(), who)
