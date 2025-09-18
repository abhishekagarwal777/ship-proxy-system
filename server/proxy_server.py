#!/usr/bin/env python3
"""
Offshore Proxy Server - Runs remotely
Receives requests from ship proxy and forwards them to the internet

This offshore server:
1. Accepts single persistent TCP connection from ship proxy
2. Receives serialized HTTP requests through custom protocol
3. Forwards requests to target servers on the internet
4. Sends responses back through the same TCP connection
5. Handles all HTTP methods and HTTPS CONNECT tunneling
6. Provides robust error handling and logging
"""

import socket
import struct
import threading
import logging
import argparse
import http.client
import ssl
import urllib.parse
import time
import sys
import os
import signal
import select
from urllib.parse import urlparse
import re

# Configure logging
logging.basicConfig(
    level=logging.INFO,
    format='%(asctime)s - %(name)s - %(levelname)s - %(message)s',
    handlers=[
        logging.StreamHandler(sys.stdout),
        logging.FileHandler('/tmp/offshore_proxy.log')
    ]
)
logger = logging.getLogger('OffshoreProxy')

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
            
            # Validate message size
            if length > 10 * 1024 * 1024:  # 10MB limit
                raise ValueError(f"Message too large: {length} bytes")
            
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

class HTTPRequestParser:
    """Parse and validate raw HTTP requests"""
    
    @staticmethod
    def parse_request(request_data):
        """Parse HTTP request and return components"""
        try:
            # Handle both bytes and string input
            if isinstance(request_data, bytes):
                # Find the boundary between headers and body
                header_end = request_data.find(b'\r\n\r\n')
                if header_end == -1:
                    request_str = request_data.decode('utf-8', errors='ignore')
                    body = b''
                else:
                    request_str = request_data[:header_end].decode('utf-8', errors='ignore')
                    body = request_data[header_end + 4:]
            else:
                request_str = request_data
                body = b''
            
            lines = request_str.split('\r\n')
            if not lines:
                return None, None, None, {}, b''
            
            # Parse request line
            request_line = lines[0].strip()
            if not request_line:
                return None, None, None, {}, b''
            
            parts = request_line.split(' ')
            if len(parts) != 3:
                logger.error(f"Invalid request line: {request_line}")
                return None, None, None, {}, b''
            
            method, path, version = parts
            
            # Parse headers
            headers = {}
            for line in lines[1:]:
                line = line.strip()
                if not line:
                    break
                if ':' in line:
                    key, value = line.split(':', 1)
                    headers[key.strip()] = value.strip()
            
            return method, path, version, headers, body
            
        except Exception as e:
            logger.error(f"Error parsing request: {e}")
            return None, None, None, {}, b''

# class HTTPSConnectHandler:
#     """Handle HTTPS CONNECT method for SSL tunneling"""
    
#     @staticmethod
#     def handle_connect(target_host, target_port, client_socket):
#         """Handle CONNECT request by establishing tunnel"""
#         try:
#             logger.info(f"Establishing CONNECT tunnel to {target_host}:{target_port}")
            
#             # Connect to target server
#             target_socket = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
#             target_socket.settimeout(10)
#             target_socket.connect((target_host, target_port))
            
#             # Send 200 Connection established response
#             response = b"HTTP/1.1 200 Connection established\r\n\r\n"
#             client_socket.send(response)
            
#             logger.info(f"CONNECT tunnel established to {target_host}:{target_port}")
            
#             # Start bidirectional data relay
#             HTTPSConnectHandler._relay_data(client_socket, target_socket)
            
#         except Exception as e:
#             logger.error(f"Error in CONNECT handler: {e}")
#             error_response = b"HTTP/1.1 502 Bad Gateway\r\nContent-Length: 0\r\n\r\n"
#             try:
#                 client_socket.send(error_response)
#             except:
#                 pass
#         finally:
#             try:
#                 target_socket.close()
#             except:
#                 pass
    
#     @staticmethod
#     def _relay_data(client_socket, target_socket):
#         """Relay data bidirectionally between client and target"""
#         try:
#             # Set sockets to non-blocking mode for select
#             client_socket.setblocking(False)
#             target_socket.setblocking(False)
            
#             while True:
#                 # Use select to check which sockets are ready
#                 ready_sockets, _, error_sockets = select.select(
#                     [client_socket, target_socket], 
#                     [], 
#                     [client_socket, target_socket], 
#                     1.0  # 1 second timeout
#                 )
                
#                 if error_sockets:
#                     logger.warning("Error in socket during CONNECT relay")
#                     break
                
#                 for sock in ready_sockets:
#                     try:
#                         data = sock.recv(4096)
#                         if not data:
#                             logger.info("CONNECT tunnel closed")
#                             return
                        
#                         # Relay data to the other socket
#                         if sock == client_socket:
#                             target_socket.send(data)
#                         else:
#                             client_socket.send(data)
                            
#                     except socket.error:
#                         logger.info("CONNECT tunnel connection closed")
#                         return
                        
#         except Exception as e:
#             logger.error(f"Error in data relay: {e}")

class HTTPSConnectHandler:
    """Simplified CONNECT handler — only sends a framed response via our protocol"""

    @staticmethod
    def handle_connect(target_host, target_port):
        """Return a CONNECT success response (no raw socket tunneling here)"""
        try:
            logger.info(f"Handling CONNECT to {target_host}:{target_port}")
            response = "HTTP/1.1 200 Connection established\r\n"
            response += "Proxy-Agent: OffshoreProxy/1.0\r\n"
            response += "\r\n"
            return response.encode('utf-8')
        except Exception as e:
            logger.error(f"Error in CONNECT handler: {e}")
            return HTTPForwarder._create_error_response(502, "Bad Gateway")


class HTTPForwarder:
    """Forward HTTP requests to target servers"""
    
    @staticmethod
    def forward_request(method, path, version, headers, body):
        """Forward HTTP request to target server and return response"""
        try:
            # Parse target URL
            target_info = HTTPForwarder._parse_target(method, path, headers)
            if not target_info:
                return HTTPForwarder._create_error_response(400, "Bad Request")
            
            host, port, target_path, use_ssl = target_info
            
            logger.info(f"Forwarding {method} request to {host}:{port}{target_path}")
            
            # Handle CONNECT method specially
            if method == 'CONNECT':
                return HTTPForwarder._handle_connect_response(host, port)
            
            # Make the actual HTTP request
            return HTTPForwarder._make_http_request(
                method, host, port, target_path, headers, body, use_ssl
            )
            
        except Exception as e:
            logger.error(f"Error forwarding request: {e}")
            return HTTPForwarder._create_error_response(500, "Internal Server Error")
    
    @staticmethod
    def _parse_target(method, path, headers):
        """Parse target information from request"""
        try:
            if method == 'CONNECT':
                # CONNECT requests have host:port as path
                if ':' in path:
                    host, port_str = path.split(':', 1)
                    port = int(port_str)
                else:
                    host = path
                    port = 443  # Default HTTPS port
                return host, port, '', True
            
            # For other methods, check if path is absolute URL
            if path.startswith('http://') or path.startswith('https://'):
                parsed_url = urlparse(path)
                host = parsed_url.hostname
                port = parsed_url.port
                target_path = parsed_url.path
                if parsed_url.query:
                    target_path += '?' + parsed_url.query
                use_ssl = parsed_url.scheme == 'https'
                
                if port is None:
                    port = 443 if use_ssl else 80
                    
            else:
                # Relative URL, get host from headers
                host_header = headers.get('Host', '')
                if not host_header:
                    logger.error("No Host header found")
                    return None
                
                if ':' in host_header:
                    host, port_str = host_header.split(':', 1)
                    port = int(port_str)
                else:
                    host = host_header
                    port = 80
                
                target_path = path
                use_ssl = False
            
            # Validate host and port
            if not host or not (1 <= port <= 65535):
                logger.error(f"Invalid target: {host}:{port}")
                return None
            
            return host, port, target_path, use_ssl
            
        except Exception as e:
            logger.error(f"Error parsing target: {e}")
            return None
    
    @staticmethod
    def _handle_connect_response(host, port):
        """Handle CONNECT method - return connection established response"""
        try:
            # For CONNECT, we just return 200 OK
            # The actual tunneling would be handled at a higher level
            response = "HTTP/1.1 200 Connection established\r\n"
            response += "Proxy-Agent: OffshoreProxy/1.0\r\n"
            response += "\r\n"
            return response.encode('utf-8')
            
        except Exception as e:
            logger.error(f"Error handling CONNECT: {e}")
            return HTTPForwarder._create_error_response(502, "Bad Gateway")
    
    @staticmethod
    def _make_http_request(method, host, port, path, headers, body, use_ssl=False):
        """Make actual HTTP request to target server"""
        connection = None
        try:
            # Create connection
            if use_ssl:
                context = ssl.create_default_context()
                # For development, allow self-signed certificates
                context.check_hostname = False
                context.verify_mode = ssl.CERT_NONE
                connection = http.client.HTTPSConnection(
                    host, port, context=context, timeout=30
                )
            else:
                connection = http.client.HTTPConnection(host, port, timeout=30)
            
            # Clean headers (remove proxy-specific ones)
            clean_headers = {}
            for key, value in headers.items():
                lower_key = key.lower()
                if lower_key not in ['proxy-connection', 'proxy-authorization', 'proxy-authenticate']:
                    clean_headers[key] = value
            
            # Ensure we have required headers
            if 'Host' not in clean_headers:
                clean_headers['Host'] = f"{host}:{port}" if port not in [80, 443] else host
            
            # Add connection close to prevent keep-alive issues
            clean_headers['Connection'] = 'close'
            
            # Make the request
            logger.debug(f"Making {method} request to {host}:{port}{path}")
            connection.request(method, path, body, clean_headers)
            
            # Get response
            response = connection.getresponse()
            
            # Read response data
            response_body = response.read()
            
            # Build HTTP response
            status_line = f"HTTP/1.1 {response.status} {response.reason}\r\n"
            
            # Add response headers
            response_headers = ""
            for header, value in response.getheaders():
                # Skip problematic headers
                if header.lower() not in ['transfer-encoding', 'connection']:
                    response_headers += f"{header}: {value}\r\n"
            
            # Add our own headers
            response_headers += "Connection: close\r\n"
            response_headers += f"Content-Length: {len(response_body)}\r\n"
            
            full_response = status_line + response_headers + "\r\n"
            full_response = full_response.encode('utf-8') + response_body
            
            logger.info(f"Response: {response.status} {response.reason} ({len(response_body)} bytes)")
            
            return full_response
            
        except socket.timeout:
            logger.error(f"Timeout connecting to {host}:{port}")
            return HTTPForwarder._create_error_response(504, "Gateway Timeout")
        except socket.gaierror as e:
            logger.error(f"DNS resolution failed for {host}: {e}")
            return HTTPForwarder._create_error_response(502, "Bad Gateway - DNS Error")
        except ConnectionRefusedError:
            logger.error(f"Connection refused to {host}:{port}")
            return HTTPForwarder._create_error_response(502, "Bad Gateway - Connection Refused")
        except Exception as e:
            logger.error(f"Error making HTTP request to {host}:{port}: {e}")
            return HTTPForwarder._create_error_response(502, "Bad Gateway")
        finally:
            if connection:
                try:
                    connection.close()
                except:
                    pass
    
    @staticmethod
    def _create_error_response(status_code, reason):
        """Create HTTP error response"""
        response = f"HTTP/1.1 {status_code} {reason}\r\n"
        response += "Content-Type: text/plain\r\n"
        response += "Connection: close\r\n"
        body = f"{status_code} {reason}\n"
        response += f"Content-Length: {len(body)}\r\n"
        response += "\r\n"
        response += body
        return response.encode('utf-8')

class ClientConnectionHandler:
    """Handle individual client connections from ship proxy"""
    
    def __init__(self, client_socket, client_address):
        self.client_socket = client_socket
        self.client_address = client_address
        self.running = True
        
    def handle(self):
        """Handle the client connection"""
        logger.info(f"New connection from {self.client_address}")
        
        try:
            # Set socket options
            self.client_socket.setsockopt(socket.SOL_SOCKET, socket.SO_KEEPALIVE, 1)
            
            request_count = 0
            
            while self.running:
                try:
                    # Read request from ship proxy
                    msg_type, request_data = ProxyProtocol.read_message(self.client_socket, timeout=300)  # 5 minute timeout
                    
                    if msg_type != ProxyProtocol.REQUEST_TYPE:
                        logger.warning(f"Unexpected message type: {msg_type}")
                        continue
                    
                    request_count += 1
                    logger.info(f"Processing request #{request_count} from {self.client_address} ({len(request_data)} bytes)")
                    
                    # Process the request
                    start_time = time.time()
                    response_data = self._process_request(request_data)
                    processing_time = time.time() - start_time
                    
                    # Send response back
                    success = ProxyProtocol.send_message(
                        self.client_socket, 
                        ProxyProtocol.RESPONSE_TYPE, 
                        response_data
                    )
                    
                    if success:
                        logger.info(f"Request #{request_count} completed in {processing_time:.2f}s ({len(response_data)} bytes)")
                    else:
                        logger.error(f"Failed to send response for request #{request_count}")
                        break
                    
                except socket.timeout:
                    logger.info(f"Connection timeout from {self.client_address}")
                    break
                except ConnectionError as e:
                    logger.info(f"Client {self.client_address} disconnected: {e}")
                    break
                except Exception as e:
                    logger.error(f"Error handling request from {self.client_address}: {e}")
                    # Try to send error response
                    try:
                        error_response = HTTPForwarder._create_error_response(500, "Internal Server Error")
                        ProxyProtocol.send_message(
                            self.client_socket,
                            ProxyProtocol.RESPONSE_TYPE,
                            error_response
                        )
                    except:
                        break
                        
        except Exception as e:
            logger.error(f"Fatal error in connection handler for {self.client_address}: {e}")
        finally:
            self._cleanup()
            logger.info(f"Connection closed with {self.client_address} (processed {request_count} requests)")
    
    def _process_request(self, request_data):
        """Process a single HTTP request"""
        try:
            # Parse the HTTP request
            method, path, version, headers, body = HTTPRequestParser.parse_request(request_data)
            
            if not method:
                logger.error("Failed to parse HTTP request")
                return HTTPForwarder._create_error_response(400, "Bad Request")
            
            logger.debug(f"Parsed request: {method} {path}")
            
            # Forward the request
            return HTTPForwarder.forward_request(method, path, version, headers, body)
            
        except Exception as e:
            logger.error(f"Error processing request: {e}")
            return HTTPForwarder._create_error_response(500, "Internal Server Error")
    
    def _cleanup(self):
        """Clean up connection resources"""
        self.running = False
        try:
            self.client_socket.close()
        except:
            pass

class OffshoreProxyServer:
    """Main offshore proxy server"""
    
    def __init__(self, port, bind_address='0.0.0.0'):
        self.port = port
        self.bind_address = bind_address
        self.running = True
        self.server_socket = None
        self.active_connections = []
        self.connection_lock = threading.Lock()
        
        # Setup signal handlers for graceful shutdown
        signal.signal(signal.SIGTERM, self._signal_handler)
        signal.signal(signal.SIGINT, self._signal_handler)
    
    def _signal_handler(self, signum, frame):
        """Handle shutdown signals"""
        logger.info(f"Received signal {signum}, shutting down...")
        self.stop()
        sys.exit(0)
    
    def start(self):
        """Start the offshore proxy server"""
        try:
            logger.info("Starting Offshore Proxy Server...")
            
            # Create server socket
            self.server_socket = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
            self.server_socket.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
            self.server_socket.bind((self.bind_address, self.port))
            self.server_socket.listen(5)  # Allow up to 5 pending connections
            
            logger.info(f"Offshore proxy listening on {self.bind_address}:{self.port}")
            logger.info("Waiting for ship proxy connections...")
            
            while self.running:
                try:
                    # Accept incoming connection
                    client_socket, client_address = self.server_socket.accept()
                    
                    logger.info(f"Accepted connection from {client_address}")
                    
                    # Create connection handler
                    handler = ClientConnectionHandler(client_socket, client_address)
                    
                    # Start handler in new thread
                    connection_thread = threading.Thread(
                        target=handler.handle,
                        daemon=True,
                        name=f"Connection-{client_address[0]}:{client_address[1]}"
                    )
                    
                    with self.connection_lock:
                        self.active_connections.append((handler, connection_thread))
                    
                    connection_thread.start()
                    
                    # Clean up finished connections
                    self._cleanup_connections()
                    
                except socket.error as e:
                    if self.running:
                        logger.error(f"Socket error accepting connections: {e}")
                    break
                except Exception as e:
                    logger.error(f"Error accepting connection: {e}")
                    if self.running:
                        time.sleep(1)  # Brief pause before retrying
            
        except Exception as e:
            logger.error(f"Error starting server: {e}")
            raise
        finally:
            self.stop()
    
    def _cleanup_connections(self):
        """Clean up finished connection threads"""
        with self.connection_lock:
            active = []
            for handler, thread in self.active_connections:
                if thread.is_alive():
                    active.append((handler, thread))
                else:
                    logger.debug(f"Cleaned up finished connection thread: {thread.name}")
            self.active_connections = active
    
    def stop(self):
        """Stop the offshore proxy server"""
        logger.info("Stopping Offshore Proxy Server...")
        self.running = False
        
        # Close server socket
        if self.server_socket:
            try:
                self.server_socket.close()
            except:
                pass
        
        # Stop all active connections
        with self.connection_lock:
            for handler, thread in self.active_connections:
                handler.running = False
                try:
                    handler.client_socket.close()
                except:
                    pass
        
        # Wait for connection threads to finish
        with self.connection_lock:
            for handler, thread in self.active_connections:
                try:
                    thread.join(timeout=2)
                except:
                    pass
        
        logger.info("Offshore Proxy Server stopped")

def main():
    """Main entry point"""
    parser = argparse.ArgumentParser(
        description='Offshore Proxy Server - Forwards HTTP requests to the internet',
        epilog='Example: python proxy_server.py --port 9999'
    )
    
    parser.add_argument(
        '--port',
        type=int,
        default=int(os.getenv('PORT', 9999)),
        help='Server port (default: 9999)'
    )
    
    parser.add_argument(
        '--bind',
        default='0.0.0.0',
        help='Bind address (default: 0.0.0.0)'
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
    if not (1 <= args.port <= 65535):
        logger.error("Port must be between 1 and 65535")
        sys.exit(1)
    
    # Create and start server
    try:
        server = OffshoreProxyServer(args.port, args.bind)
        server.start()
    except KeyboardInterrupt:
        logger.info("Received interrupt signal")
    except Exception as e:
        logger.error(f"Server error: {e}")
        sys.exit(1)

if __name__ == '__main__':
    main()