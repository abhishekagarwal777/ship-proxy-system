#!/usr/bin/env python3
"""
Ship Proxy Client - Runs on the cruise ship
Accepts HTTP proxy connections and forwards them through a single TCP connection

This proxy client:
1. Listens on port 8080 for incoming HTTP proxy requests
2. Queues all requests for sequential processing
3. Maintains a single persistent TCP connection to the offshore server
4. Supports all HTTP methods (GET, POST, PUT, DELETE, etc.)
5. Handles HTTPS via CONNECT method
6. Works with curl and browser configurations
"""

import socket
import threading
import queue
import struct
import argparse
import logging
import time
import sys
import os
import signal
from urllib.parse import urlparse
from http.server import BaseHTTPRequestHandler, HTTPServer
from socketserver import ThreadingMixIn
import re

# Configure logging
logging.basicConfig(
    level=logging.INFO,
    format='%(asctime)s - %(name)s - %(levelname)s - %(message)s',
    handlers=[
        logging.StreamHandler(sys.stdout),
        logging.FileHandler('/tmp/ship_proxy.log')
    ]
)
logger = logging.getLogger('ShipProxy')

class ProxyProtocol:
    """Simple protocol for sending messages over TCP between ship and offshore"""
    
    REQUEST_TYPE = 0
    RESPONSE_TYPE = 1
    
    @staticmethod
    def send_message(sock, msg_type, payload):
        """Send a message with type and payload over TCP socket"""
        try:
            if isinstance(payload, str):
                payload = payload.encode('utf-8')
            
            length = len(payload)
            # Pack as big-endian: 4 bytes length + 1 byte type
            header = struct.pack('>IB', length, msg_type)
            
            # Send header and payload
            sock.sendall(header)
            if payload:
                sock.sendall(payload)
            
            logger.debug(f"Sent message type {msg_type}, length {length}")
            return True
            
        except Exception as e:
            logger.error(f"Error sending message: {e}")
            return False
    
    @staticmethod
    def read_message(sock, timeout=30):
        """Read a message and return (msg_type, payload)"""
        try:
            # Set socket timeout
            original_timeout = sock.gettimeout()
            sock.settimeout(timeout)
            
            # Read header (5 bytes: 4 for length + 1 for type)
            header_data = b''
            while len(header_data) < 5:
                chunk = sock.recv(5 - len(header_data))
                if not chunk:
                    raise ConnectionError("Connection closed while reading header")
                header_data += chunk
            
            length, msg_type = struct.unpack('>IB', header_data)
            logger.debug(f"Reading message type {msg_type}, length {length}")
            
            # Read payload
            payload = b''
            while len(payload) < length:
                remaining = length - len(payload)
                chunk = sock.recv(min(remaining, 8192))  # Read in chunks
                if not chunk:
                    raise ConnectionError("Connection closed while reading payload")
                payload += chunk
            
            # Restore original timeout
            sock.settimeout(original_timeout)
            
            return msg_type, payload
            
        except socket.timeout:
            logger.error(f"Timeout reading message after {timeout} seconds")
            raise
        except Exception as e:
            logger.error(f"Error reading message: {e}")
            raise

class ConnectionManager:
    """Manages the persistent TCP connection to offshore server"""
    
    def __init__(self, offshore_host, offshore_port, max_retries=5):
        self.offshore_host = offshore_host
        self.offshore_port = offshore_port
        self.max_retries = max_retries
        self.tcp_socket = None
        self.connection_lock = threading.Lock()
        self.connected = False
        
    def connect(self):
        """Establish connection to offshore server with retry logic"""
        with self.connection_lock:
            retry_count = 0
            while retry_count < self.max_retries:
                try:
                    if self.tcp_socket:
                        self.tcp_socket.close()
                    
                    logger.info(f"Attempting to connect to {self.offshore_host}:{self.offshore_port} (attempt {retry_count + 1})")
                    
                    self.tcp_socket = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
                    self.tcp_socket.setsockopt(socket.SOL_SOCKET, socket.SO_KEEPALIVE, 1)
                    self.tcp_socket.settimeout(10)  # 10 second connection timeout
                    
                    self.tcp_socket.connect((self.offshore_host, self.offshore_port))
                    self.connected = True
                    
                    logger.info(f"Successfully connected to offshore server {self.offshore_host}:{self.offshore_port}")
                    return True
                    
                except Exception as e:
                    retry_count += 1
                    logger.error(f"Connection attempt {retry_count} failed: {e}")
                    if retry_count < self.max_retries:
                        time.sleep(min(2 ** retry_count, 30))  # Exponential backoff, max 30s
                    
            logger.error(f"Failed to connect after {self.max_retries} attempts")
            self.connected = False
            return False
    
    def disconnect(self):
        """Close the connection"""
        with self.connection_lock:
            if self.tcp_socket:
                try:
                    self.tcp_socket.close()
                except:
                    pass
                finally:
                    self.tcp_socket = None
                    self.connected = False
                    logger.info("Disconnected from offshore server")
    
    def send_request(self, request_data):
        """Send request and receive response"""
        with self.connection_lock:
            if not self.connected or not self.tcp_socket:
                logger.warning("Not connected, attempting to reconnect...")
                if not self.connect():
                    return None
            
            try:
                # Send request
                success = ProxyProtocol.send_message(
                    self.tcp_socket, 
                    ProxyProtocol.REQUEST_TYPE, 
                    request_data
                )
                
                if not success:
                    logger.error("Failed to send request")
                    self.connected = False
                    return None
                
                # Receive response
                msg_type, response_data = ProxyProtocol.read_message(self.tcp_socket)
                
                if msg_type != ProxyProtocol.RESPONSE_TYPE:
                    logger.error(f"Unexpected message type: {msg_type}")
                    return None
                
                return response_data
                
            except Exception as e:
                logger.error(f"Error in send_request: {e}")
                self.connected = False
                self.tcp_socket = None
                return None

class RequestProcessor:
    """Handles sequential processing of requests through single TCP connection"""
    
    def __init__(self, connection_manager):
        self.connection_manager = connection_manager
        self.request_queue = queue.Queue()
        self.running = True
        self.worker_thread = None
        
    def start(self):
        """Start the request processor thread"""
        self.worker_thread = threading.Thread(target=self._process_requests, daemon=True)
        self.worker_thread.start()
        logger.info("Request processor started")
        
    def stop(self):
        """Stop the request processor"""
        self.running = False
        if self.worker_thread:
            self.worker_thread.join(timeout=5)
        logger.info("Request processor stopped")
    
    def queue_request(self, request_data, response_callback, error_callback):
        """Queue a request for processing"""
        request_item = {
            'data': request_data,
            'response_callback': response_callback,
            'error_callback': error_callback,
            'timestamp': time.time()
        }
        self.request_queue.put(request_item)
        logger.debug(f"Queued request, queue size: {self.request_queue.qsize()}")
    
    def _process_requests(self):
        """Main processing loop - handles requests sequentially"""
        while self.running:
            try:
                # Get next request from queue with timeout
                try:
                    request_item = self.request_queue.get(timeout=1)
                except queue.Empty:
                    continue
                
                start_time = time.time()
                logger.info(f"Processing request (queue size: {self.request_queue.qsize()})")
                
                # Send request through TCP connection
                response_data = self.connection_manager.send_request(request_item['data'])
                
                processing_time = time.time() - start_time
                
                if response_data is not None:
                    logger.info(f"Request processed successfully in {processing_time:.2f}s")
                    request_item['response_callback'](response_data)
                else:
                    logger.error(f"Request failed after {processing_time:.2f}s")
                    request_item['error_callback']("Failed to process request through offshore server")
                
                self.request_queue.task_done()
                
            except Exception as e:
                logger.error(f"Error in request processor: {e}")
                if 'request_item' in locals():
                    try:
                        request_item['error_callback'](str(e))
                        self.request_queue.task_done()
                    except:
                        pass
                time.sleep(0.1)

# class ProxyRequestHandler(BaseHTTPRequestHandler):
#     """HTTP proxy request handler - handles incoming requests from browsers/curl"""
    
#     def __init__(self, request, client_address, server):
#         self.response_received = threading.Event()
#         self.response_data = None
#         self.error_message = None
#         super().__init__(request, client_address, server)
    
#     def log_message(self, format, *args):
#         """Override to use our logger"""
#         logger.info(f"{self.client_address[0]} - {format % args}")
    
#     def log_error(self, format, *args):
#         """Override to use our logger for errors"""
#         logger.error(f"{self.client_address[0]} - {format % args}")
    
#     def version_string(self):
#         """Return server version string"""
#         return "ShipProxy/1.0"
    
#     def do_CONNECT(self):
#         """Handle HTTPS CONNECT method for SSL tunneling"""
#         try:
#             logger.info(f"CONNECT request to {self.path}")
            
#             # Parse the target host and port
#             if ':' in self.path:
#                 host, port = self.path.split(':', 1)
#                 try:
#                     port = int(port)
#                 except ValueError:
#                     self.send_error(400, "Invalid port in CONNECT request")
#                     return
#             else:
#                 host = self.path
#                 port = 443  # Default HTTPS port
            
#             # Create the raw HTTP CONNECT request
#             request_line = f"CONNECT {self.path} HTTP/1.1\r\n"
            
#             # Add headers
#             headers_str = ""
#             for header, value in self.headers.items():
#                 headers_str += f"{header}: {value}\r\n"
            
#             # Add proxy connection header if not present
#             if 'Proxy-Connection' not in self.headers:
#                 headers_str += "Proxy-Connection: keep-alive\r\n"
            
#             request_data = (request_line + headers_str + "\r\n").encode('utf-8')
            
#             # Queue the CONNECT request
#             self.server.processor.queue_request(
#                 request_data,
#                 self._handle_response,
#                 self._handle_error
#             )
            
#             # Wait for response
#             if self.response_received.wait(timeout=30):
#                 if self.response_data:
#                     # Send response to client
#                     self.wfile.write(self.response_data)
#                     self.wfile.flush()
                    
#                     # Check if connection was established (200 status)
#                     response_str = self.response_data.decode('utf-8', errors='ignore')
#                     if '200 Connection established' in response_str or '200 OK' in response_str:
#                         logger.info(f"CONNECT tunnel established to {self.path}")
#                         # For this demo, we acknowledge the tunnel but don't implement full tunneling
#                         # In production, you'd need bidirectional data relay here
#                     else:
#                         logger.warning(f"CONNECT failed: {response_str.split()[0:3]}")
#                 else:
#                     self.send_error(500, self.error_message or "CONNECT request failed")
#             else:
#                 logger.error("CONNECT request timeout")
#                 self.send_error(504, "Gateway timeout")
                
#         except Exception as e:
#             logger.error(f"Error in CONNECT: {e}")
#             self.send_error(500, f"CONNECT error: {str(e)}")
    
#     def _handle_http_request(self):
#         """Handle regular HTTP requests (GET, POST, PUT, DELETE, etc.)"""
#         try:
#             logger.info(f"{self.command} request to {self.path}")
            
#             # Reconstruct the full HTTP request
#             request_line = f"{self.command} {self.path} HTTP/1.1\r\n"
            
#             # Process headers
#             headers_str = ""
#             for header, value in self.headers.items():
#                 # Skip proxy-specific headers
#                 if header.lower() not in ['proxy-connection', 'proxy-authorization']:
#                     headers_str += f"{header}: {value}\r\n"
            
#             # Ensure Connection header is set
#             if 'Connection' not in self.headers:
#                 headers_str += "Connection: close\r\n"
            
#             # Read request body if present
#             content_length = int(self.headers.get('Content-Length', 0))
#             body = b''
#             if content_length > 0:
#                 try:
#                     body = self.rfile.read(content_length)
#                 except Exception as e:
#                     logger.error(f"Error reading request body: {e}")
#                     self.send_error(400, "Error reading request body")
#                     return
            
#             # Combine request parts
#             request_data = (request_line + headers_str + "\r\n").encode('utf-8') + body
            
#             logger.debug(f"Request size: {len(request_data)} bytes")
            
#             # Queue the request for processing
#             self.server.processor.queue_request(
#                 request_data,
#                 self._handle_response,
#                 self._handle_error
#             )
            
#             # Wait for response with timeout
#             if self.response_received.wait(timeout=60):  # 60 second timeout
#                 if self.response_data:
#                     # Send response to client
#                     self.wfile.write(self.response_data)
#                     self.wfile.flush()
#                     logger.debug(f"Sent response ({len(self.response_data)} bytes)")
#                 else:
#                     error_msg = self.error_message or "Request processing failed"
#                     logger.error(f"Request failed: {error_msg}")
#                     self.send_error(502, error_msg)
#             else:
#                 logger.error("Request timeout")
#                 self.send_error(504, "Gateway timeout - request took too long")
                
#         except Exception as e:
#             logger.error(f"Error handling HTTP request: {e}")
#             self.send_error(500, f"Internal server error: {str(e)}")
    
#     def _handle_response(self, response_data):
#         """Callback for when response is received from offshore server"""
#         self.response_data = response_data
#         self.response_received.set()
    
#     def _handle_error(self, error_message):
#         """Callback for when an error occurs"""
#         self.error_message = error_message
#         self.response_received.set()
    
#     # Handle all HTTP methods by routing to the main handler
#     def do_GET(self):
#         self._handle_http_request()
    
#     def do_POST(self):
#         self._handle_http_request()
    
#     def do_PUT(self):
#         self._handle_http_request()
    
#     def do_DELETE(self):
#         self._handle_http_request()
    
#     def do_HEAD(self):
#         self._handle_http_request()
    
#     def do_OPTIONS(self):
#         self._handle_http_request()
    
#     def do_PATCH(self):
#         self._handle_http_request()
    
#     def do_TRACE(self):
#         self._handle_http_request()


# class ProxyRequestHandler(BaseHTTPRequestHandler):
#     """HTTP proxy request handler - handles incoming requests from browsers/curl"""

#     def __init__(self, request, client_address, server):
#         self.response_received = threading.Event()
#         self.response_data = None
#         self.error_message = None
#         super().__init__(request, client_address, server)

#     def log_message(self, format, *args):
#         """Override to use our logger"""
#         logger.info(f"{self.client_address[0]} - {format % args}")

#     def log_error(self, format, *args):
#         """Override to use our logger for errors"""
#         logger.error(f"{self.client_address[0]} - {format % args}")

#     def version_string(self):
#         """Return server version string"""
#         return "ShipProxy/1.0"

#     def do_CONNECT(self):
#         """Handle HTTPS CONNECT method for SSL tunneling"""
#         try:
#             logger.info(f"CONNECT request to {self.path}")

#             # Parse the target host and port
#             if ':' in self.path:
#                 host, port = self.path.split(':', 1)
#                 try:
#                     port = int(port)
#                 except ValueError:
#                     self.send_error(400, "Invalid port in CONNECT request")
#                     return
#             else:
#                 host = self.path
#                 port = 443  # Default HTTPS port

#             logger.debug(f"CONNECT target parsed: host={host}, port={port}")

#             # Send 200 Connection Established immediately (browser expects this)
#             self.wfile.write(b"HTTP/1.1 200 Connection established\r\n\r\n")
#             self.wfile.flush()

#             # Now tunnel raw TCP data until either side closes
#             self._tunnel_data(self.connection, host, port)

#         except Exception as e:
#             logger.error(f"Error in CONNECT: {e}", exc_info=True)
#             self.send_error(500, f"CONNECT error: {str(e)}")

#     def _tunnel_data(self, client_socket, target_host, target_port):
#         """Bidirectional relay for HTTPS tunneling"""
#         try:
#             target_socket = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
#             target_socket.connect((target_host, target_port))
#             logger.info(f"CONNECT tunnel established to {target_host}:{target_port}")

#             client_socket.setblocking(False)
#             target_socket.setblocking(False)

#             while True:
#                 rlist, _, _ = select.select([client_socket, target_socket], [], [], 1.0)
#                 for sock in rlist:
#                     data = sock.recv(8192)
#                     if not data:
#                         return
#                     if sock is client_socket:
#                         target_socket.sendall(data)
#                     else:
#                         client_socket.sendall(data)

#         except Exception as e:
#             logger.error(f"Tunnel error: {e}", exc_info=True)
#         finally:
#             try:
#                 target_socket.close()
#             except:
#                 pass

#     def _handle_http_request(self):
#         """Handle regular HTTP requests (GET, POST, PUT, DELETE, etc.)"""
#         try:
#             # Log raw request info
#             logger.debug(f"Raw request line: {self.requestline}")
#             for header, value in self.headers.items():
#                 logger.debug(f"Header: {header}: {value}")

#             logger.info(f"{self.command} request to {self.path}")

#             # Reconstruct the full HTTP request
#             request_line = f"{self.command} {self.path} HTTP/1.1\r\n"

#             # Process headers
#             headers_str = ""
#             for header, value in self.headers.items():
#                 if header.lower() not in ['proxy-connection', 'proxy-authorization']:
#                     headers_str += f"{header}: {value}\r\n"

#             if 'Connection' not in self.headers:
#                 headers_str += "Connection: close\r\n"

#             # Read request body if present
#             content_length = int(self.headers.get('Content-Length', 0))
#             body = b''
#             if content_length > 0:
#                 try:
#                     body = self.rfile.read(content_length)
#                 except Exception as e:
#                     logger.error(f"Error reading request body: {e}", exc_info=True)
#                     self.send_error(400, "Error reading request body")
#                     return

#             # Combine request
#             request_data = (request_line + headers_str + "\r\n").encode('utf-8') + body
#             logger.debug(f"Final request size: {len(request_data)} bytes")

#             # Queue the request
#             self.server.processor.queue_request(
#                 request_data,
#                 self._handle_response,
#                 self._handle_error
#             )

#             # Wait for response
#             if self.response_received.wait(timeout=60):
#                 if self.response_data:
#                     self.wfile.write(self.response_data)
#                     self.wfile.flush()
#                     logger.debug(f"Sent response ({len(self.response_data)} bytes)")
#                 else:
#                     error_msg = self.error_message or "Request processing failed"
#                     logger.error(f"Request failed: {error_msg}")
#                     self.send_error(502, error_msg)
#             else:
#                 logger.error("Request timeout")
#                 self.send_error(504, "Gateway timeout - request took too long")

#         except Exception as e:
#             logger.error(f"Error handling HTTP request: {e}", exc_info=True)
#             self.send_error(500, f"Internal server error: {str(e)}")

#     def _handle_response(self, response_data):
#         """Callback for when response is received from offshore server"""
#         self.response_data = response_data
#         self.response_received.set()

#     def _handle_error(self, error_message):
#         """Callback for when an error occurs"""
#         self.error_message = error_message
#         self.response_received.set()

#     # Route all HTTP verbs
#     def do_GET(self): self._handle_http_request()
#     def do_POST(self): self._handle_http_request()
#     def do_PUT(self): self._handle_http_request()
#     def do_DELETE(self): self._handle_http_request()
#     def do_HEAD(self): self._handle_http_request()
#     def do_OPTIONS(self): self._handle_http_request()
#     def do_PATCH(self): self._handle_http_request()
#     def do_TRACE(self): self._handle_http_request()




#PROXY REQUEST HANDLER
class ProxyRequestHandler(BaseHTTPRequestHandler):
    """HTTP proxy request handler - handles incoming requests from browsers/curl"""

    def __init__(self, request, client_address, server):
        self.response_received = threading.Event()
        self.response_data = None
        self.error_message = None
        super().__init__(request, client_address, server)

    # ----------------------
    # Logging overrides
    # ----------------------
    def log_message(self, format, *args):
        logger.info(f"{self.client_address[0]} - {format % args}")

    def log_error(self, format, *args):
        logger.error(f"{self.client_address[0]} - {format % args}")

    def version_string(self):
        return "ShipProxy/1.0"

    # ----------------------
    # CONNECT method (HTTPS)
    # ----------------------
    def do_CONNECT(self):
        """Handle HTTPS CONNECT requests for tunneling"""
        try:
            logger.info(f"CONNECT request to {self.path}")

            # Parse host:port
            if ":" in self.path:
                host, port = self.path.split(":", 1)
                try:
                    port = int(port)
                except ValueError:
                    self.send_error(400, "Invalid port in CONNECT request")
                    return
            else:
                host, port = self.path, 443

            logger.debug(f"CONNECT target parsed: host={host}, port={port}")

            # Try connecting upstream before acknowledging
            target_socket = socket.create_connection((host, port))
            logger.info(f"Upstream CONNECT to {host}:{port} successful")

            # Acknowledge tunnel to client
            self.wfile.write(b"HTTP/1.1 200 Connection established\r\n")
            self.wfile.write(b"Proxy-Agent: ShipProxy/1.0\r\n")
            self.wfile.write(b"\r\n")
            self.wfile.flush()

            # Tunnel raw data
            self._tunnel_data(self.connection, target_socket)

        except Exception as e:
            logger.error(f"CONNECT error: {e}", exc_info=True)
            try:
                self.send_error(502, f"CONNECT error: {e}")
            except Exception:
                pass

    def _tunnel_data(self, client_socket, target_socket):
        """Bidirectional relay for HTTPS CONNECT"""
        try:
            client_socket.setblocking(False)
            target_socket.setblocking(False)

            while True:
                rlist, _, _ = select.select([client_socket, target_socket], [], [], 1.0)
                for sock in rlist:
                    data = sock.recv(8192)
                    if not data:
                        logger.debug("CONNECT tunnel closed by one side")
                        return
                    if sock is client_socket:
                        target_socket.sendall(data)
                    else:
                        client_socket.sendall(data)

        except Exception as e:
            logger.error(f"Tunnel error: {e}", exc_info=True)
        finally:
            try:
                target_socket.close()
            except:
                pass

    # ----------------------
    # Normal HTTP requests
    # ----------------------
    def _handle_http_request(self):
        try:
            logger.info(f"{self.command} request to {self.path}")
            logger.debug(f"Raw request line: {self.requestline}")

            # Request line
            request_line = f"{self.command} {self.path} HTTP/1.1\r\n"

            # Headers
            headers_str = ""
            for header, value in self.headers.items():
                if header.lower() not in ["proxy-connection", "proxy-authorization"]:
                    headers_str += f"{header}: {value}\r\n"

            if "Connection" not in self.headers:
                headers_str += "Connection: close\r\n"

            # Body
            body = b""
            content_length = int(self.headers.get("Content-Length", 0))
            if content_length > 0:
                try:
                    body = self.rfile.read(content_length)
                except Exception as e:
                    logger.error(f"Error reading request body: {e}", exc_info=True)
                    self.send_error(400, "Error reading request body")
                    return

            # Combine
            request_data = (request_line + headers_str + "\r\n").encode("utf-8") + body
            logger.debug(f"Built request ({len(request_data)} bytes)")

            # Send to offshore processor
            self.server.processor.queue_request(
                request_data,
                self._handle_response,
                self._handle_error
            )

            # Wait for response
            if self.response_received.wait(timeout=60):
                if self.response_data:
                    try:
                        self.wfile.write(self.response_data)
                        self.wfile.flush()
                        logger.debug(f"Sent response ({len(self.response_data)} bytes)")
                    except Exception as e:
                        logger.error(f"Failed writing response: {e}", exc_info=True)
                else:
                    error_msg = self.error_message or "Request processing failed"
                    self.send_error(502, error_msg)
            else:
                logger.error("Request timeout")
                self.send_error(504, "Gateway Timeout")

        except Exception as e:
            logger.error(f"Error handling HTTP request: {e}", exc_info=True)
            self.send_error(500, f"Internal server error: {e}")

    # ----------------------
    # Callbacks
    # ----------------------
    def _handle_response(self, response_data):
        logger.debug(f"Received response from offshore ({len(response_data)} bytes)")
        self.response_data = response_data
        self.response_received.set()

    def _handle_error(self, error_message):
        logger.error(f"Error from offshore server: {error_message}")
        self.error_message = error_message
        self.response_received.set()

    # ----------------------
    # Route verbs
    # ----------------------
    def do_GET(self): self._handle_http_request()
    def do_POST(self): self._handle_http_request()
    def do_PUT(self): self._handle_http_request()
    def do_DELETE(self): self._handle_http_request()
    def do_HEAD(self): self._handle_http_request()
    def do_OPTIONS(self): self._handle_http_request()
    def do_PATCH(self): self._handle_http_request()
    def do_TRACE(self): self._handle_http_request()








class ThreadedHTTPServer(ThreadingMixIn, HTTPServer):
    """Threaded HTTP server that can handle multiple concurrent connections"""
    daemon_threads = True
    allow_reuse_address = True
    
    def __init__(self, server_address, request_handler_class, processor):
        self.processor = processor
        super().__init__(server_address, request_handler_class)

class ShipProxyServer:
    """Main ship proxy server class"""
    
    def __init__(self, port, offshore_host, offshore_port):
        self.port = port
        self.offshore_host = offshore_host
        self.offshore_port = offshore_port
        
        # Initialize components
        self.connection_manager = ConnectionManager(offshore_host, offshore_port)
        self.processor = RequestProcessor(self.connection_manager)
        self.http_server = None
        
        # Setup signal handlers for graceful shutdown
        signal.signal(signal.SIGTERM, self._signal_handler)
        signal.signal(signal.SIGINT, self._signal_handler)
    
    def _signal_handler(self, signum, frame):
        """Handle shutdown signals"""
        logger.info(f"Received signal {signum}, shutting down...")
        self.stop()
        sys.exit(0)
    
    def start(self):
        """Start the ship proxy server"""
        try:
            logger.info("Starting Ship Proxy Server...")
            
            # Start request processor
            self.processor.start()
            
            # Create HTTP server
            self.http_server = ThreadedHTTPServer(
                ('0.0.0.0', self.port),
                ProxyRequestHandler,
                self.processor
            )
            
            logger.info(f"Ship proxy listening on port {self.port}")
            logger.info(f"Offshore server: {self.offshore_host}:{self.offshore_port}")
            logger.info("Proxy is ready! Configure your browser or use curl:")
            logger.info(f"  curl -x http://localhost:{self.port} http://httpforever.com/")
            
            # Start serving requests
            self.http_server.serve_forever()
            
        except Exception as e:
            logger.error(f"Error starting server: {e}")
            self.stop()
            raise
    
    def stop(self):
        """Stop the ship proxy server"""
        logger.info("Stopping Ship Proxy Server...")
        
        if self.http_server:
            self.http_server.shutdown()
            self.http_server.server_close()
        
        if self.processor:
            self.processor.stop()
        
        if self.connection_manager:
            self.connection_manager.disconnect()
        
        logger.info("Ship Proxy Server stopped")

def main():
    """Main entry point"""
    parser = argparse.ArgumentParser(
        description='Ship Proxy Client - Routes HTTP requests through single TCP connection',
        epilog='Example: python proxy_client.py --offshore-host remote.server.com --offshore-port 9999'
    )
    
    parser.add_argument(
        '--offshore-host',
        default=os.getenv('OFFSHORE_HOST', 'localhost'),
        help='Offshore server hostname (default: localhost)'
    )
    
    parser.add_argument(
        '--offshore-port',
        type=int,
        default=int(os.getenv('OFFSHORE_PORT', 9999)),
        help='Offshore server port (default: 9999)'
    )
    
    parser.add_argument(
        '--port',
        type=int,
        default=8080,
        help='Local proxy port (default: 8080)'
    )
    
    parser.add_argument(
        '--log-level',
        choices=['DEBUG', 'INFO', 'WARNING', 'ERROR'],
        default='INFO',
        help='Log level (default: INFO)'
    )
    
    args = parser.parse_args()
    
    # Set log level
    logging.getLogger().setLevel(getattr(logging, args.log_level))
    
    # Validate arguments
    if not args.offshore_host:
        logger.error("Offshore host is required")
        sys.exit(1)
    
    if not (1 <= args.offshore_port <= 65535):
        logger.error("Offshore port must be between 1 and 65535")
        sys.exit(1)
    
    if not (1 <= args.port <= 65535):
        logger.error("Local port must be between 1 and 65535")
        sys.exit(1)
    
    # Create and start server
    try:
        server = ShipProxyServer(args.port, args.offshore_host, args.offshore_port)
        server.start()
    except KeyboardInterrupt:
        logger.info("Received interrupt signal")
    except Exception as e:
        logger.error(f"Server error: {e}")
        sys.exit(1)

if __name__ == '__main__':
    main()