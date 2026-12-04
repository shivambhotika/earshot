/**
 * Nothing Pilot — Zero-Knowledge E2EE Relay + Cloud Agent Webhook Bridge (Cloudflare Workers + Durable Objects)
 *
 * Routes:
 *   GET  /room/:deviceID              -> WebSocket room for E2EE Mac <-> Phone sync
 *   POST /webhook/:source/:deviceID   -> Cloud agent webhook (Devin, GitHub Actions, etc.) forwarded to room
 */

export class PilotRoom {
  constructor(state) {
    this.state = state;
    this.sockets = new Set();
  }

  async fetch(request) {
    const url = new URL(request.url);

    // Cloud agent webhook (e.g., Devin session update / approval request)
    if (request.method === "POST" && url.pathname.startsWith("/webhook/")) {
      const bodyText = await request.text();
      const source = url.pathname.split("/")[2] || "cloud";
      const envelope = JSON.stringify({
        type: "cloud_webhook",
        source,
        receivedAt: new Date().toISOString(),
        payload: bodyText,
      });
      let delivered = 0;
      for (const peer of this.sockets) {
        if (peer.readyState === 1) {
          peer.send(envelope);
          delivered++;
        }
      }
      return new Response(JSON.stringify({ ok: true, source, delivered }), {
        headers: { "Content-Type": "application/json" },
      });
    }

    if (request.headers.get("Upgrade") !== "websocket") {
      return new Response("Nothing Pilot E2EE Relay Ready", { status: 200 });
    }

    const pair = new WebSocketPair();
    const [client, server] = Object.values(pair);
    server.accept();
    this.sockets.add(server);

    server.addEventListener("message", (event) => {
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

    const roomMatch = url.pathname.match(/^\/room\/([a-zA-Z0-9_-]{24,64})$/);
    if (roomMatch) {
      const id = env.PILOT_ROOMS.idFromName(roomMatch[1]);
      return env.PILOT_ROOMS.get(id).fetch(request);
    }

    const hookMatch = url.pathname.match(/^\/webhook\/([a-zA-Z0-9_-]{2,32})\/([a-zA-Z0-9_-]{24,64})$/);
    if (hookMatch && request.method === "POST") {
      if (!env.WEBHOOK_SECRET || request.headers.get("X-Webhook-Token") !== env.WEBHOOK_SECRET) {
        return new Response("Unauthorized", { status: 401 });
      }
      const id = env.PILOT_ROOMS.idFromName(hookMatch[2]);
      return env.PILOT_ROOMS.get(id).fetch(request);
    }

    return new Response(JSON.stringify({ service: "nothing-pilot-relay", status: "ok" }), {
      headers: { "Content-Type": "application/json" },
    });
  },
};
