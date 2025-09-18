# Ship Proxy System

A cost-optimized proxy solution designed for cruise ships to minimize satellite internet expenses.  
The system ensures that all outbound HTTP/S requests from the ship are routed through a **single persistent TCP connection** to an offshore proxy server.  

---

## 🔎 Problem Statement

Satellite ISPs charge based on the **number of TCP connections**, not the volume of data.  
Without optimization, every HTTP request from passengers or crew would open a new TCP connection, incurring high costs.

**Goal:**  
- Design a proxy system where **all HTTP/S traffic flows through one persistent TCP connection**.
- Ensure **reliability over unstable links** (satellite).
- Maintain **browser compatibility** (set `localhost:8080` as proxy).
- Support **all HTTP methods** (GET, POST, PUT, DELETE, CONNECT).
- Provide **Dockerized deployments** for easy rollout.

---

## 🛠️ System Architecture

[ Browser / curl ] ---> [ Ship Proxy (Client) ] ===TCP===> [ Offshore Proxy (Server) ] ---> [ Internet ]

markdown


### Components

1. **Ship Proxy (Client)**
   - Runs inside the ship’s LAN.
   - Accepts HTTP proxy requests on **port 8080**.
   - Queues incoming requests and forwards them **sequentially** over a single TCP connection.
   - For HTTPS, handles the `CONNECT` method and establishes a tunnel.

2. **Offshore Proxy (Server)**
   - Runs in the cloud or remote datacenter.
   - Listens on **port 9999** for the persistent TCP connection.
   - Forwards serialized requests to the internet using standard libraries.
   - Receives responses and transmits them back over the same TCP link.

3. **Framing Protocol (Custom)**
   - Since TCP is stream-oriented, we need a way to separate multiple requests/responses.
   - Each message is wrapped in a header:
     - **4 bytes** → payload length (`uint32`, big-endian).
     - **1 byte**  → message type (`0=request`, `1=response`).
     - **payload** → raw HTTP request/response.

---

## 📂 Folder Structure

/Users/abhishekagarwal/WORKSPACES/CODES/ship-proxy-system/
├── client
│   ├── Dockerfile
│   ├── proxy_client.py
│   └── requirements.txt
├── docker-compose.yml
├── README.md
├── scripts
│   ├── build.sh
│   ├── run-local.sh
│   └── test.sh
└── server
    ├── Dockerfile
    ├── proxy_server.py
    └── requirements.txt

4 directories, 11 files

---

## ⚙️ Technical Workflow

1. **Ship Proxy (client.py)**  
   - Accepts a request from browser/curl (`GET / HTTP/1.1\r\nHost: example.com\r\n...`).  
   - Serializes the full raw HTTP request.  
   - Wraps it in the framing protocol and pushes it to the persistent TCP socket.  
   - Waits for a response message.  
   - Writes the response back to the original requesting client.

2. **Offshore Proxy (server.py)**  
   - Reads framed request from TCP stream.  
   - Uses `http.client` (or sockets for CONNECT) to send the request to the target host.  
   - Collects raw HTTP response (headers + body).  
   - Wraps response in framing protocol and sends it back.

3. **Sequential Handling**  
   - Only one request is processed at a time on the TCP link.  
   - If three users send requests simultaneously:  
     - Request 1 is processed fully → response sent back.  
     - Then Request 2 → response.  
     - Then Request 3.  
   - Ensures stability and prevents corruption over unstable satellite connections.

4. **HTTPS Handling (`CONNECT`)**  
   - Browser sends `CONNECT example.com:443 HTTP/1.1`.  
   - Ship Proxy forwards this as a framed request to Offshore Proxy.  
   - Offshore Proxy establishes a TCP tunnel to the destination.  
   - Bytes are relayed back and forth unmodified until tunnel closes.

---

## 📦 Installation & Setup

### Prerequisites
- Python 3.12+
- Docker & Docker Compose
- Git

---

## ▶️ Running Locally (Without Docker)

### 1. Start Offshore Proxy
```
cd server
python3 server.py --host 0.0.0.0 --port 9999

2. Start Ship Proxy
cd client
python3 client.py --offshore-host 127.0.0.1 --offshore-port 9999 --listen-port 8080

3. Test
# HTTP
curl -x http://localhost:8080 http://httpforever.com/

# HTTPS
curl -x http://localhost:8080 https://example.com/
🐳 Running with Docker
Build Images


docker build -t ship-proxy-client ./client
docker build -t ship-proxy-server ./server
Run Offshore Proxy


docker run -p 9999:9999 ship-proxy-server
Run Ship Proxy (link to server)


docker run -p 8080:8080 \
    -e OFFSHORE_HOST=host.docker.internal \
    -e OFFSHORE_PORT=9999 \
    ship-proxy-client
Verify with curl


curl -x http://localhost:8080 http://httpforever.com/
🧪 Testing on Different OS
macOS/Linux


curl -x http://localhost:8080 http://httpforever.com/
Windows PowerShell
powershell

curl.exe -x http://localhost:8080 http://httpforever.com/
📊 Features
🔗 Single persistent TCP connection between ship and offshore.

🌐 Supports all HTTP methods (GET, POST, PUT, DELETE, etc.).

🔒 Supports HTTPS tunneling (CONNECT).

⏱ Sequential queuing → ensures no request overlap.

🐳 Dockerized deployment (client + server).

🖥 Cross-platform support (macOS, Linux, Windows).

🚀 Future Improvements
Automatic reconnection if TCP link drops.

Add TLS encryption between ship and offshore proxy.

Authentication (Basic/Token-based).

Improved logging & monitoring.

Multiplexing optimization (while keeping satellite constraints in mind).

📜 License
MIT License

yaml


---

This README is **ready-to-use** and also **interview-friendly** — it documents the architecture, protocol design, sequential handling logic, and deployment steps in depth.  