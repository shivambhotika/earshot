/**
 * Nothing Pilot — Zero-Knowledge E2EE Relay (Cloudflare Workers + Durable Objects)
 *
 * Security model:
 * - Mac and Phone pair via QR code exchanging a 256-bit AES-GCM key.
 * - This relay ONLY forwards opaque base64 ciphertext blobs between connected WebSockets
 *   in the same `deviceID` room. It NEVER sees plaintext commands, code, or approvals.
 */

export class PilotRoom {
  constructor(state) {
    this.state = state;
    this.sockets = new Set();
  }

  async fetch(request) {
    if (request.headers.get("Upgrade") !== "websocket") {
      return new Response("Nothing Pilot E2EE Relay Ready", { status: 200 });
    }

    const pair = new WebSocketPair();
    const [client, server] = Object.values(pair);
    server.accept();
    this.sockets.add(server);

    server.addEventListener("message", (event) => {
      // Broadcast opaque encrypted frame to all other peers in this device room
      for (const peer of this.sockets) {
        if (peer !== server && peer.readyState === 1) {
          peer.send(event.data);
        }
      }
    });

    const cleanup = () => this.sockets.delete(server);
    server.addEventListener("close", cleanup);
    server.addEventListener("error", cleanup);

    return new Response(null, { status: 101, webSocket: client });
  }
}

export default {
  async fetch(request, env) {
    const url = new URL(request.url);
    const match = url.pathname.match(/^\/room\/([a-zA-Z0-9_-]{4,64})$/);
    if (!match) {
      return new Response(JSON.stringify({ service: "nothing-pilot-relay", status: "ok" }), {
        headers: { "Content-Type": "application/json" },
      });
    }
    const id = env.PILOT_ROOMS.idFromName(match[1]);
    const stub = env.PILOT_ROOMS.get(id);
    return stub.fetch(request);
  },
};
