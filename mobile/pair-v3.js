// Earshot Pairing v3 (Part B1) — Pure-JS X25519 + HKDF-SHA256 + AES-256-GCM
// Works in Safari/Chrome over plain LAN HTTP (where WebCrypto crypto.subtle is unavailable)
// and in Node.js for cross-language test vector verification against Swift & Java.
(function (root) {
  "use strict";

  const LEGACY_LINK_ERROR = "This pairing link is from an older version. Scan the new code on your Mac.";
  const HKDF_INFO = "earshot-pair-v3";

  function b64ToBytes(b64) {
    if (typeof Buffer !== "undefined") {
      return new Uint8Array(Buffer.from(b64, "base64"));
    }
    const bin = atob(b64);
    const out = new Uint8Array(bin.length);
    for (let i = 0; i < bin.length; i++) out[i] = bin.charCodeAt(i);
    return out;
  }

  function bytesToB64(bytes) {
    if (typeof Buffer !== "undefined") {
      return Buffer.from(bytes).toString("base64");
    }
    let bin = "";
    for (let i = 0; i < bytes.length; i++) bin += String.fromCharCode(bytes[i]);
    return btoa(bin);
  }

  function utf8ToBytes(str) {
    return new TextEncoder().encode(str);
  }

  function bytesToUtf8(bytes) {
    return new TextDecoder().decode(bytes);
  }

  // ---- SHA-256 ----
  const K256 = new Uint32Array([
    0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
    0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
    0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
    0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
    0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
    0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
    0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
    0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
  ]);

  function sha256(bytes) {
    const bitLen = bytes.length * 8;
    const padLen = ((bytes.length + 9 + 63) & ~63);
    const buf = new Uint8Array(padLen);
    buf.set(bytes);
    buf[bytes.length] = 0x80;
    const view = new DataView(buf.buffer);
    view.setUint32(padLen - 8, Math.floor(bitLen / 0x100000000), false);
    view.setUint32(padLen - 4, bitLen >>> 0, false);

    let h0 = 0x6a09e667, h1 = 0xbb67ae85, h2 = 0x3c6ef372, h3 = 0xa54ff53a;
    let h4 = 0x510e527f, h5 = 0x9b05688c, h6 = 0x1f83d9ab, h7 = 0x5be0cd19;
    const w = new Uint32Array(64);

    for (let off = 0; off < padLen; off += 64) {
      for (let i = 0; i < 16; i++) w[i] = view.getUint32(off + i * 4, false);
      for (let i = 16; i < 64; i++) {
        const s0 = ((w[i - 15] >>> 7) | (w[i - 15] << 25)) ^ ((w[i - 15] >>> 18) | (w[i - 15] << 14)) ^ (w[i - 15] >>> 3);
        const s1 = ((w[i - 2] >>> 17) | (w[i - 2] << 15)) ^ ((w[i - 2] >>> 19) | (w[i - 2] << 13)) ^ (w[i - 2] >>> 10);
        w[i] = (w[i - 16] + s0 + w[i - 7] + s1) >>> 0;
      }
      let a = h0, b = h1, c = h2, d = h3, e = h4, f = h5, g = h6, h = h7;
      for (let i = 0; i < 64; i++) {
        const S1 = ((e >>> 6) | (e << 26)) ^ ((e >>> 11) | (e << 21)) ^ ((e >>> 25) | (e << 7));
        const ch = (e & f) ^ ((~e) & g);
        const t1 = (h + S1 + ch + K256[i] + w[i]) >>> 0;
        const S0 = ((a >>> 2) | (a << 30)) ^ ((a >>> 13) | (a << 19)) ^ ((a >>> 22) | (a << 10));
        const maj = (a & b) ^ (a & c) ^ (b & c);
        const t2 = (S0 + maj) >>> 0;
        h = g; g = f; f = e; e = (d + t1) >>> 0;
        d = c; c = b; b = a; a = (t1 + t2) >>> 0;
      }
      h0 = (h0 + a) >>> 0; h1 = (h1 + b) >>> 0; h2 = (h2 + c) >>> 0; h3 = (h3 + d) >>> 0;
      h4 = (h4 + e) >>> 0; h5 = (h5 + f) >>> 0; h6 = (h6 + g) >>> 0; h7 = (h7 + h) >>> 0;
    }
    const out = new Uint8Array(32);
    const ov = new DataView(out.buffer);
    ov.setUint32(0, h0, false); ov.setUint32(4, h1, false); ov.setUint32(8, h2, false); ov.setUint32(12, h3, false);
    ov.setUint32(16, h4, false); ov.setUint32(20, h5, false); ov.setUint32(24, h6, false); ov.setUint32(28, h7, false);
    return out;
  }

  function hmacSha256(keyBytes, msgBytes) {
    let k = keyBytes.length > 64 ? sha256(keyBytes) : keyBytes;
    const ipad = new Uint8Array(64 + msgBytes.length);
    const opad = new Uint8Array(64 + 32);
    for (let i = 0; i < 64; i++) {
      const kb = i < k.length ? k[i] : 0;
      ipad[i] = kb ^ 0x36;
      opad[i] = kb ^ 0x5c;
    }
    ipad.set(msgBytes, 64);
    opad.set(sha256(ipad), 64);
    return sha256(opad);
  }

  function hkdfSha256(ikm, salt, info, length) {
    const prk = hmacSha256(salt.length ? salt : new Uint8Array(32), ikm);
    const out = new Uint8Array(length);
    let t = new Uint8Array(0);
    let pos = 0;
    let counter = 1;
    while (pos < length) {
      const input = new Uint8Array(t.length + info.length + 1);
      input.set(t, 0);
      input.set(info, t.length);
      input[t.length + info.length] = counter++;
      t = hmacSha256(prk, input);
      const take = Math.min(t.length, length - pos);
      out.set(t.subarray(0, take), pos);
      pos += take;
    }
    return out;
  }

  // ---- RFC 7748 X25519 (BigInt) ----
  const P = (1n << 255n) - 19n;
  const A24 = 121665n;

  function modP(x) {
    const r = x % P;
    return r >= 0n ? r : r + P;
  }

  function powP(base, exp) {
    let result = 1n;
    let b = modP(base);
    let e = exp;
    while (e > 0n) {
      if (e & 1n) result = (result * b) % P;
      b = (b * b) % P;
      e >>= 1n;
    }
    return result;
  }

  function decodeLE(bytes) {
    let v = 0n;
    for (let i = 31; i >= 0; i--) v = (v << 8n) | BigInt(bytes[i]);
    return v;
  }

  function encodeLE(v) {
    const out = new Uint8Array(32);
    let x = modP(v);
    for (let i = 0; i < 32; i++) {
      out[i] = Number(x & 0xffn);
      x >>= 8n;
    }
    return out;
  }

  function x25519(scalarBytes, uBytes) {
    const kArr = new Uint8Array(scalarBytes);
    kArr[0] &= 248;
    kArr[31] &= 127;
    kArr[31] |= 64;
    const k = decodeLE(kArr);

    const uArr = new Uint8Array(uBytes);
    uArr[31] &= 127;
    const u = decodeLE(uArr) % P;

    let x1 = u, x2 = 1n, z2 = 0n, x3 = u, z3 = 1n;
    let swap = 0n;
    for (let t = 254n; t >= 0n; t--) {
      const kt = (k >> t) & 1n;
      swap ^= kt;
      if (swap === 1n) {
        [x2, x3] = [x3, x2];
        [z2, z3] = [z3, z2];
      }
      swap = kt;
      const A = modP(x2 + z2);
      const AA = (A * A) % P;
      const B = modP(x2 - z2);
      const BB = (B * B) % P;
      const E = modP(AA - BB);
      const C = modP(x3 + z3);
      const D = modP(x3 - z3);
      const DA = (D * A) % P;
      const CB = (C * B) % P;
      const daPlusCb = modP(DA + CB);
      const daMinusCb = modP(DA - CB);
      x3 = (daPlusCb * daPlusCb) % P;
      z3 = (x1 * ((daMinusCb * daMinusCb) % P)) % P;
      x2 = (AA * BB) % P;
      z2 = (E * modP(AA + (A24 * E) % P)) % P;
    }
    if (swap === 1n) {
      [x2, x3] = [x3, x2];
      [z2, z3] = [z3, z2];
    }
    const result = (x2 * powP(z2, P - 2n)) % P;
    return encodeLE(result);
  }

  function generateKeyPair() {
    const priv = new Uint8Array(32);
    if (typeof crypto !== "undefined" && typeof crypto.getRandomValues === "function") {
      crypto.getRandomValues(priv);
    } else if (typeof require !== "undefined") {
      const nodeCrypto = require("crypto");
      priv.set(nodeCrypto.randomBytes(32));
    } else {
      throw new Error("No CSPRNG available");
    }
    const basePoint = new Uint8Array(32);
    basePoint[0] = 9;
    const pub = x25519(priv, basePoint);
    return { privateKey: priv, publicKey: pub };
  }

  // ---- Pure-JS AES-256 + GCM ----
  const SBOX = new Uint8Array([
    0x63,0x7c,0x77,0x7b,0xf2,0x6b,0x6f,0xc5,0x30,0x01,0x67,0x2b,0xfe,0xd7,0xab,0x76,
    0xca,0x82,0xc9,0x7d,0xfa,0x59,0x47,0xf0,0xad,0xd4,0xa2,0xaf,0x9c,0xa4,0x72,0xc0,
    0xb7,0xfd,0x93,0x26,0x36,0x3f,0xf7,0xcc,0x34,0xa5,0xe5,0xf1,0x71,0xd8,0x31,0x15,
    0x04,0xc7,0x23,0xc3,0x18,0x96,0x05,0x9a,0x07,0x12,0x80,0xe2,0xeb,0x27,0xb2,0x75,
    0x09,0x83,0x2c,0x1a,0x1b,0x6e,0x5a,0xa0,0x52,0x3b,0xd6,0xb3,0x29,0xe3,0x2f,0x84,
    0x53,0xd1,0x00,0xed,0x20,0xfc,0xb1,0x5b,0x6a,0xcb,0xbe,0x39,0x4a,0x4c,0x58,0xcf,
    0xd0,0xef,0xaa,0xfb,0x43,0x4d,0x33,0x85,0x45,0xf9,0x02,0x7f,0x50,0x3c,0x9f,0xa8,
    0x51,0xa3,0x40,0x8f,0x92,0x9d,0x38,0xf5,0xbc,0xb6,0xda,0x21,0x10,0xff,0xf3,0xd2,
    0xcd,0x0c,0x13,0xec,0x5f,0x97,0x44,0x17,0xc4,0xa7,0x7e,0x3d,0x64,0x5d,0x19,0x73,
    0x60,0x81,0x4f,0xdc,0x22,0x2a,0x90,0x88,0x46,0xee,0xb8,0x14,0xde,0x5e,0x0b,0xdb,
    0xe0,0x32,0x3a,0x0a,0x49,0x06,0x24,0x5c,0xc2,0xd3,0xac,0x62,0x91,0x95,0xe4,0x79,
    0xe7,0xc8,0x37,0x6d,0x8d,0xd5,0x4e,0xa9,0x6c,0x56,0xf4,0xea,0x65,0x7a,0xae,0x08,
    0xba,0x78,0x25,0x2e,0x1c,0xa6,0xb4,0xc6,0xe8,0xdd,0x74,0x1f,0x4b,0xbd,0x8b,0x8a,
    0x70,0x3e,0xb5,0x66,0x48,0x03,0xf6,0x0e,0x61,0x35,0x57,0xb9,0x86,0xc1,0x1d,0x9e,
    0xe1,0xf8,0x98,0x11,0x69,0xd9,0x8e,0x94,0x9b,0x1e,0x87,0xe9,0xce,0x55,0x28,0xdf,
    0x8c,0xa1,0x89,0x0d,0xbf,0xe6,0x42,0x68,0x41,0x99,0x2d,0x0f,0xb0,0x54,0xbb,0x16,
  ]);
  const RCON = [0x01, 0x02, 0x04, 0x08, 0x10, 0x20, 0x40];

  function aes256ExpandKey(key) {
    const rk = new Uint8Array(240);
    rk.set(key);
    let rconIdx = 0;
    for (let i = 32; i < 240; i += 4) {
      let t0 = rk[i - 4], t1 = rk[i - 3], t2 = rk[i - 2], t3 = rk[i - 1];
      if (i % 32 === 0) {
        const tmp = SBOX[t0];
        t0 = SBOX[t1] ^ RCON[rconIdx++];
        t1 = SBOX[t2];
        t2 = SBOX[t3];
        t3 = tmp;
      } else if (i % 32 === 16) {
        t0 = SBOX[t0]; t1 = SBOX[t1]; t2 = SBOX[t2]; t3 = SBOX[t3];
      }
      rk[i] = rk[i - 32] ^ t0;
      rk[i + 1] = rk[i - 31] ^ t1;
      rk[i + 2] = rk[i - 30] ^ t2;
      rk[i + 3] = rk[i - 29] ^ t3;
    }
    return rk;
  }

  function xtime(x) {
    return ((x << 1) ^ ((x & 0x80) ? 0x1b : 0)) & 0xff;
  }

  function aes256EncryptBlock(rk, input) {
    const s = new Uint8Array(16);
    for (let i = 0; i < 16; i++) s[i] = input[i] ^ rk[i];
    for (let round = 1; round <= 14; round++) {
      // SubBytes + ShiftRows
      const t = new Uint8Array(16);
      t[0]  = SBOX[s[0]];  t[1]  = SBOX[s[5]];  t[2]  = SBOX[s[10]]; t[3]  = SBOX[s[15]];
      t[4]  = SBOX[s[4]];  t[5]  = SBOX[s[9]];  t[6]  = SBOX[s[14]]; t[7]  = SBOX[s[3]];
      t[8]  = SBOX[s[8]];  t[9]  = SBOX[s[13]]; t[10] = SBOX[s[2]];  t[11] = SBOX[s[7]];
      t[12] = SBOX[s[12]]; t[13] = SBOX[s[1]];  t[14] = SBOX[s[6]];  t[15] = SBOX[s[11]];

      if (round < 14) {
        for (let c = 0; c < 16; c += 4) {
          const a0 = t[c], a1 = t[c + 1], a2 = t[c + 2], a3 = t[c + 3];
          const u = a0 ^ a1 ^ a2 ^ a3;
          s[c]     = a0 ^ u ^ xtime(a0 ^ a1);
          s[c + 1] = a1 ^ u ^ xtime(a1 ^ a2);
          s[c + 2] = a2 ^ u ^ xtime(a2 ^ a3);
          s[c + 3] = a3 ^ u ^ xtime(a3 ^ a0);
        }
      } else {
        s.set(t);
      }
      const ro = round * 16;
      for (let i = 0; i < 16; i++) s[i] ^= rk[ro + i];
    }
    return s;
  }

  function gf128Mul(x, y) {
    let z = 0n;
    let v = 0n;
    for (let i = 0; i < 16; i++) v = (v << 8n) | BigInt(y[i]);
    const R = 0xe1n << 120n;
    for (let i = 0; i < 128; i++) {
      const bit = (x[i >> 3] >> (7 - (i & 7))) & 1;
      if (bit) z ^= v;
      const lsb = v & 1n;
      v >>= 1n;
      if (lsb) v ^= R;
    }
    const out = new Uint8Array(16);
    for (let i = 15; i >= 0; i--) {
      out[i] = Number(z & 0xffn);
      z >>= 8n;
    }
    return out;
  }

  function ghash(H, aad, ciphertext) {
    let y = new Uint8Array(16);
    function updateBlocks(data) {
      for (let off = 0; off < data.length; off += 16) {
        const blk = new Uint8Array(16);
        blk.set(data.subarray(off, Math.min(off + 16, data.length)));
        for (let i = 0; i < 16; i++) y[i] ^= blk[i];
        y = gf128Mul(y, H);
      }
    }
    updateBlocks(aad);
    updateBlocks(ciphertext);
    const lenBlk = new Uint8Array(16);
    const lv = new DataView(lenBlk.buffer);
    const aadBits = aad.length * 8;
    const ctBits = ciphertext.length * 8;
    lv.setUint32(0, Math.floor(aadBits / 0x100000000), false);
    lv.setUint32(4, aadBits >>> 0, false);
    lv.setUint32(8, Math.floor(ctBits / 0x100000000), false);
    lv.setUint32(12, ctBits >>> 0, false);
    for (let i = 0; i < 16; i++) y[i] ^= lenBlk[i];
    return gf128Mul(y, H);
  }

  function aes256GcmOpen(key, combined) {
    if (combined.length < 28) throw new Error("Ciphertext too short");
    const nonce = combined.subarray(0, 12);
    const ciphertext = combined.subarray(12, combined.length - 16);
    const tag = combined.subarray(combined.length - 16);

    const rk = aes256ExpandKey(key);
    const H = aes256EncryptBlock(rk, new Uint8Array(16));

    const j0 = new Uint8Array(16);
    j0.set(nonce, 0);
    j0[15] = 1;

    // Verify tag first (constant-time comparison)
    const s = ghash(H, new Uint8Array(0), ciphertext);
    const eJ0 = aes256EncryptBlock(rk, j0);
    let diff = 0;
    for (let i = 0; i < 16; i++) diff |= (s[i] ^ eJ0[i]) ^ tag[i];
    if (diff !== 0) throw new Error("GCM authentication failed");

    // Decrypt via GCTR
    const out = new Uint8Array(ciphertext.length);
    const ctr = new Uint8Array(j0);
    const cv = new DataView(ctr.buffer);
    let counter = 2;
    for (let off = 0; off < ciphertext.length; off += 16) {
      cv.setUint32(12, counter >>> 0, false);
      counter++;
      const ks = aes256EncryptBlock(rk, ctr);
      const end = Math.min(16, ciphertext.length - off);
      for (let i = 0; i < end; i++) out[off + i] = ciphertext[off + i] ^ ks[i];
    }
    return out;
  }

  function decryptClaimPayload(phonePrivateKey, macPublicKeyBase64, token, encryptedPayloadBase64) {
    const macPub = b64ToBytes(macPublicKeyBase64);
    const shared = x25519(phonePrivateKey, macPub);
    const symKey = hkdfSha256(shared, utf8ToBytes(token), utf8ToBytes(HKDF_INFO), 32);
    const combined = b64ToBytes(encryptedPayloadBase64);
    const plaintext = aes256GcmOpen(symKey, combined);
    return JSON.parse(bytesToUtf8(plaintext));
  }

  function isLegacyKeyLink(raw) {
    if (!raw || typeof raw !== "string") return false;
    return /(?:[#?&]|^)key=/.test(raw);
  }

  function parsePairingInput(raw) {
    if (!raw || typeof raw !== "string") return null;
    const trimmed = raw.trim();
    if (isLegacyKeyLink(trimmed)) {
      return { legacy: true, error: LEGACY_LINK_ERROR };
    }
    const hashIdx = trimmed.indexOf("#");
    const frag = hashIdx >= 0 ? trimmed.slice(hashIdx + 1) : trimmed;
    const params = new URLSearchParams(frag);
    const token = params.get("t");
    if (!token) return null;
    const host = params.get("h") || "";
    const port = params.get("p") || "";
    const version = Number(params.get("v") || "3");
    let origin = "";
    try {
      if (/^https?:\/\//i.test(trimmed)) {
        origin = new URL(trimmed).origin;
      }
    } catch {}
    return { legacy: false, token, host, port, version, origin };
  }

  function deriveForwardSecretMasterKey(clientPrivateKey, macPublicKeyBase64, sessionID) {
    const macPub = b64ToBytes(macPublicKeyBase64);
    const shared = x25519(clientPrivateKey, macPub);
    const salt = utf8ToBytes(`earshot-fs-v3:${sessionID}`);
    const info = utf8ToBytes("earshot-fs-master");
    return bytesToB64(hkdfSha256(shared, salt, info, 32));
  }

  const api = {
    LEGACY_LINK_ERROR,
    b64ToBytes,
    bytesToB64,
    x25519,
    hkdfSha256,
    aes256GcmOpen,
    generateKeyPair,
    decryptClaimPayload,
    deriveForwardSecretMasterKey,
    isLegacyKeyLink,
    parsePairingInput,
  };

  if (typeof module !== "undefined" && module.exports) {
    module.exports = api;
  } else {
    root.EarshotPairV3 = api;
  }
})(typeof globalThis !== "undefined" ? globalThis : this);
