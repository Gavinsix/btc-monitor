package com.gavin.btcmonitor;

import java.io.*;
import java.net.*;
import java.security.MessageDigest;
import java.util.*;
import javax.net.ssl.*;

public class WsClient {
    public interface Listener {
        void onOpen();
        void onMessage(String msg);
        void onClosed(String reason);
    }
    private final String host, path;
    private final Listener listener;
    private SSLSocket socket;
    private OutputStream out;
    private volatile boolean running;
    private final Random rnd = new Random();

    public WsClient(String host, String path, Listener l) {
        this.host = host; this.path = path; this.listener = l;
    }
    public void connect() {
        running = true;
        new Thread(() -> {
            try {
                SSLSocketFactory f = (SSLSocketFactory) SSLSocketFactory.getDefault();
                socket = (SSLSocket) f.createSocket();
                socket.connect(new InetSocketAddress(host, 443), 10000);
                socket.setSoTimeout(60000);
                socket.startHandshake();
                InputStream in = socket.getInputStream();
                out = socket.getOutputStream();
                byte[] keyBytes = new byte[16]; rnd.nextBytes(keyBytes);
                String key = Base64.getEncoder().encodeToString(keyBytes);
                String req = "GET " + path + " HTTP/1.1\r\nHost: " + host + "\r\n"
                    + "Upgrade: websocket\r\nConnection: Upgrade\r\n"
                    + "Sec-WebSocket-Key: " + key + "\r\nSec-WebSocket-Version: 13\r\n"
                    + "User-Agent: BTCMonitor/1.0\r\n\r\n";
                out.write(req.getBytes("UTF-8")); out.flush();
                StringBuilder sb = new StringBuilder();
                int c; int matched = 0;
                while ((c = in.read()) != -1) {
                    sb.append((char) c);
                    if (sb.toString().endsWith("\r\n\r\n")) break;
                    if (sb.length() > 8192) throw new IOException("handshake too long");
                }
                if (!sb.toString().contains("101")) throw new IOException("handshake failed: " + sb.toString().split("\r\n")[0]);
                listener.onOpen();
                StringBuilder frag = null;
                while (running) {
                    int b0 = in.read(); if (b0 == -1) break;
                    int b1 = in.read(); if (b1 == -1) break;
                    boolean fin = (b0 & 0x80) != 0;
                    int op = b0 & 0x0F;
                    boolean masked = (b1 & 0x80) != 0;
                    long len = b1 & 0x7F;
                    if (len == 126) len = (in.read() << 8) | in.read();
                    else if (len == 127) { len = 0; for (int i = 0; i < 8; i++) len = (len << 8) | in.read(); }
                    byte[] mask = new byte[4];
                    if (masked) readFully(in, mask);
                    byte[] payload = new byte[(int) len];
                    readFully(in, payload);
                    if (masked) for (int i = 0; i < payload.length; i++) payload[i] ^= mask[i % 4];
                    if (op == 9) { sendFrame(0xA, payload); continue; }
                    if (op == 8) break;
                    if (op == 1 || op == 0) {
                        String text = new String(payload, "UTF-8");
                        if (frag == null) frag = new StringBuilder();
                        frag.append(text);
                        if (fin) { listener.onMessage(frag.toString()); frag = null; }
                    }
                }
                listener.onClosed("closed");
            } catch (Exception e) {
                if (running) listener.onClosed(String.valueOf(e));
            }
        }).start();
    }
    private void readFully(InputStream in, byte[] buf) throws IOException {
        int off = 0;
        while (off < buf.length) {
            int n = in.read(buf, off, buf.length - off);
            if (n == -1) throw new EOFException();
            off += n;
        }
    }
    public synchronized void send(String text) {
        try { sendFrame(1, text.getBytes("UTF-8")); } catch (Exception ignored) {}
    }
    private synchronized void sendFrame(int op, byte[] payload) throws IOException {
        if (out == null) return;
        ByteArrayOutputStream o = new ByteArrayOutputStream();
        o.write(0x80 | op);
        int len = payload.length;
        if (len < 126) o.write(0x80 | len);
        else if (len < 65536) { o.write(0x80 | 126); o.write(len >> 8); o.write(len); }
        else { o.write(0x80 | 127); for (int i = 7; i >= 0; i--) o.write((int) (len >> (8 * i)) & 0xFF); }
        byte[] mask = new byte[4]; rnd.nextBytes(mask);
        o.write(mask);
        for (int i = 0; i < len; i++) o.write(payload[i] ^ mask[i % 4]);
        out.write(o.toByteArray()); out.flush();
    }
    public void close() {
        running = false;
        try { if (socket != null) socket.close(); } catch (Exception ignored) {}
    }
}
