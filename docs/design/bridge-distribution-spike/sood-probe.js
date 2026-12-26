// Spike probe: does this process context have working local-network access?
// Does what node-roon-api's SOOD discovery does, but reports errors instead of
// swallowing them. Node builtins only.
//   node sood-probe.js <context-label> <log-file> [attempts] [core-host]
"use strict";
const dgram = require("dgram");
const os = require("os");
const net = require("net");
const fs = require("fs");
const crypto = require("crypto");

const [label = "unknown", logFile = "/dev/stdout", attemptsArg = "1", coreHost = ""] = process.argv.slice(2);
const SOOD_PORT = 9003;
const SOOD_GROUP = "239.255.90.90";
const ROON_SERVICE = "00720724-5143-4a9b-abac-0e50cba674bb";

const log = (o) => fs.appendFileSync(logFile, JSON.stringify({ t: new Date().toISOString(), ctx: label, ...o }) + "\n");

const buildQuery = () => {
  const props = { query_service_id: ROON_SERVICE, _tid: crypto.randomUUID() };
  const parts = [Buffer.from("SOOD"), Buffer.from([2]), Buffer.from("Q")];
  for (const [k, v] of Object.entries(props)) {
    const kb = Buffer.from(k), vb = Buffer.from(v);
    parts.push(Buffer.from([kb.length]), kb, Buffer.from([vb.length >> 8, vb.length & 0xff]), vb);
  }
  return Buffer.concat(parts);
};

const parse = (buf) => {
  if (buf.toString("utf8", 0, 4) !== "SOOD" || buf[4] !== 2) return null;
  const type = buf.toString("utf8", 5, 6), props = {};
  let pos = 6;
  while (pos < buf.length) {
    let len = buf[pos++];
    const name = buf.toString("utf8", pos, pos + len); pos += len;
    len = (buf[pos++] << 8) | buf[pos++];
    if (len === 65535) { props[name] = null; continue; }
    props[name] = buf.toString("utf8", pos, pos + len); pos += len;
  }
  return { type, props };
};

const broadcastOf = (ip, mask) => ip.split(".").map((o, i) => Number(o) | (~Number(mask.split(".")[i]) & 255)).join(".");

const lanIfaces = () => Object.entries(os.networkInterfaces()).flatMap(([name, addrs]) =>
  (addrs || []).filter((a) => a.family === "IPv4" && !a.internal).map((a) => ({ name, ip: a.address, bcast: broadcastOf(a.address, a.netmask) })));

const tcpProbe = (host, port) => new Promise((resolve) => {
  if (!host) return resolve("skipped");
  const s = net.connect({ host, port, timeout: 3000 });
  s.on("connect", () => { s.destroy(); resolve("connected"); });
  s.on("timeout", () => { s.destroy(); resolve("timeout"); });
  s.on("error", (e) => resolve(e.code || String(e)));
});

const attempt = (n) => new Promise((resolve) => {
  const result = { attempt: n, ifaces: [], sendErrors: [], membershipErrors: [], replies: [] };
  const socks = [];
  const onMsg = (via) => (buf, rinfo) => {
    const m = parse(buf);
    if (m && m.type === "R" && m.props.service_id === ROON_SERVICE) {
      result.replies.push({ via, from: rinfo.address, name: m.props.name || m.props.display_name, http_port: m.props.http_port });
    }
  };
  for (const { name, ip, bcast } of lanIfaces()) {
    result.ifaces.push(`${name}=${ip}`);
    const recv = dgram.createSocket({ type: "udp4", reuseAddr: true });
    recv.on("error", (e) => result.membershipErrors.push(`${ip} recv ${e.code}`));
    recv.on("message", onMsg(`multicast-recv@${ip}`));
    recv.bind({ port: SOOD_PORT }, () => {
      try { recv.addMembership(SOOD_GROUP, ip); } catch (e) { result.membershipErrors.push(`${ip} addMembership ${e.code}`); }
    });
    const send = dgram.createSocket({ type: "udp4" });
    send.on("error", (e) => result.sendErrors.push(`${ip} sock ${e.code}`));
    send.on("message", onMsg(`unicast-reply@${ip}`));
    send.bind({ port: 0, address: ip }, () => {
      send.setBroadcast(true); send.setMulticastTTL(1);
      const q = buildQuery();
      send.send(q, SOOD_PORT, SOOD_GROUP, (e) => e && result.sendErrors.push(`${ip} -> multicast ${e.code}`));
      send.send(q, SOOD_PORT, bcast, (e) => e && result.sendErrors.push(`${ip} -> broadcast ${e.code}`));
    });
    socks.push(recv, send);
  }
  setTimeout(async () => {
    socks.forEach((s) => { try { s.close(); } catch (_) {} });
    const seen = new Map();
    for (const r of result.replies) seen.set(`${r.from}|${r.name}`, r);
    result.cores = [...seen.values()].map((r) => `${r.name}@${r.from}:${r.http_port}`);
    result.replies = result.replies.length;
    result.tcpToCore = await tcpProbe(coreHost, 9330);
    result.ok = result.cores.length > 0 && (!coreHost || result.tcpToCore === "connected") && result.sendErrors.length === 0;
    log(result);
    resolve(result.ok);
  }, 3000);
});

(async () => {
  log({ event: "start", pid: process.pid, ppid: process.ppid, node: process.version });
  const attempts = parseInt(attemptsArg, 10);
  for (let n = 1; n <= attempts; n++) {
    if (await attempt(n)) { log({ event: "done", ok: true, attempts: n }); process.exit(0); }
    if (n < attempts) await new Promise((r) => setTimeout(r, 4000));
  }
  log({ event: "done", ok: false, attempts });
  process.exit(2);
})();
