/**
 * Encrypted Phone — WebSocket Signaling Relay Server
 *
 * This server is intentionally a dumb relay. It:
 *   1. Groups clients into rooms (by room ID).
 *   2. Forwards messages between the two peers in a room.
 *   3. Never inspects or logs message payloads — all signaling content
 *      (SDP, ICE candidates) is already AES-256-GCM encrypted by the clients.
 *
 * Deploy behind nginx/Caddy with a TLS certificate for WSS (wss://).
 *
 * Usage:
 *   npm install
 *   node server.js
 *
 * Environment variables:
 *   PORT        — listening port (default: 8080)
 *   MAX_ROOMS   — max concurrent rooms (default: 1000)
 */

const { WebSocketServer } = require('ws');
const { randomUUID } = require('crypto');

const PORT = parseInt(process.env.PORT ?? '8080', 10);
const MAX_ROOMS = parseInt(process.env.MAX_ROOMS ?? '1000', 10);

// rooms: Map<roomId, Set<{ws, peerId}>>
const rooms = new Map();

const wss = new WebSocketServer({ port: PORT });

wss.on('listening', () => {
  console.log(`[server] Signaling relay listening on ws://0.0.0.0:${PORT}`);
});

wss.on('connection', (ws, req) => {
  const clientIp = req.socket.remoteAddress;
  const peerId = randomUUID();
  let currentRoom = null;

  // Each client starts unroomed
  ws.peerId = peerId;

  ws.on('message', (raw) => {
    let msg;
    try {
      msg = JSON.parse(raw.toString());
    } catch {
      ws.send(JSON.stringify({ type: 'error', message: 'Invalid JSON' }));
      return;
    }

    const { type, room } = msg;

    switch (type) {
      case 'join': {
        if (!room || typeof room !== 'string' || room.length > 64) {
          ws.send(JSON.stringify({ type: 'error', message: 'Invalid room ID' }));
          return;
        }

        // Leave existing room if any
        leaveRoom(ws, currentRoom);

        // Find or create room
        if (!rooms.has(room)) {
          if (rooms.size >= MAX_ROOMS) {
            ws.send(JSON.stringify({ type: 'error', message: 'Server at capacity' }));
            return;
          }
          rooms.set(room, new Set());
        }

        const roomSet = rooms.get(room);
        if (roomSet.size >= 2) {
          ws.send(JSON.stringify({ type: 'error', message: 'Room is full (max 2 peers)' }));
          return;
        }

        roomSet.add(ws);
        currentRoom = room;
        ws.currentRoom = room;

        console.log(`[${room}] peer joined (${roomSet.size}/2 peers)`);

        // Notify existing peer that someone joined
        const [existingPeer] = [...roomSet].filter(p => p !== ws);
        if (existingPeer) {
          safeSend(existingPeer, { type: 'peer_joined', peerId });
          // Tell the new peer about the existing one too
          ws.send(JSON.stringify({ type: 'peer_joined', peerId: existingPeer.peerId }));
        }

        ws.send(JSON.stringify({ type: 'joined', room, peerId }));
        break;
      }

      // key_exchange, encrypted — relay to the other peer in the room
      case 'key_exchange':
      case 'encrypted': {
        if (!currentRoom) {
          ws.send(JSON.stringify({ type: 'error', message: 'Not in a room' }));
          return;
        }

        const roomSet = rooms.get(currentRoom);
        if (!roomSet) return;

        const peers = [...roomSet].filter(p => p !== ws);
        for (const peer of peers) {
          // Forward entire message as-is (we never inspect encrypted payloads)
          safeSend(peer, msg);
        }
        break;
      }

      // hangup — relay then clean up
      case 'hangup': {
        if (!currentRoom) return;
        const roomSet = rooms.get(currentRoom);
        if (!roomSet) return;
        const peers = [...roomSet].filter(p => p !== ws);
        for (const peer of peers) {
          safeSend(peer, { type: 'peer_left' });
        }
        leaveRoom(ws, currentRoom);
        currentRoom = null;
        break;
      }

      default:
        ws.send(JSON.stringify({ type: 'error', message: `Unknown type: ${type}` }));
    }
  });

  ws.on('close', () => {
    leaveRoom(ws, currentRoom);
    currentRoom = null;
  });

  ws.on('error', (err) => {
    console.error(`[server] ws error from ${clientIp}: ${err.message}`);
  });
});

// ─── helpers ────────────────────────────────────────────────────────────────

function leaveRoom(ws, roomId) {
  if (!roomId || !rooms.has(roomId)) return;
  const roomSet = rooms.get(roomId);
  roomSet.delete(ws);

  // Notify remaining peer
  for (const peer of roomSet) {
    safeSend(peer, { type: 'peer_left' });
  }

  if (roomSet.size === 0) {
    rooms.delete(roomId);
    console.log(`[${roomId}] room deleted (empty)`);
  } else {
    console.log(`[${roomId}] peer left (${roomSet.size}/2 peers)`);
  }
}

function safeSend(ws, obj) {
  if (ws.readyState === ws.OPEN) {
    ws.send(JSON.stringify(obj));
  }
}

// Graceful shutdown
process.on('SIGTERM', () => {
  wss.close(() => {
    console.log('[server] Shut down gracefully');
    process.exit(0);
  });
});
