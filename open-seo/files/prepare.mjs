// Writes the files that the scripts inside the OpenSEO image expect to find.
import { createHmac } from "node:crypto";
import { writeFileSync } from "node:fs";

const { BETTER_AUTH_SECRET = "", NGINX_REAL_IP_CONF } = process.env;
if (BETTER_AUTH_SECRET.length < 32) {
  console.error(
    "BETTER_AUTH_SECRET in the credentials Secret must have at least 32 characters.",
  );
  process.exit(1);
}

// These two secrets are used only inside the pod. Deriving them keeps them equal
// in every pod with nothing more to store. It also keeps the bucket small: each
// deployed version is named after a hash that includes them, and stays there.
const derive = (name) =>
  createHmac("sha256", BETTER_AUTH_SECRET).update(name).digest("hex");
const OPENSEO_OPERATOR_SECRET = derive("OPENSEO_OPERATOR_SECRET");
const CRAWL_GATEWAY_SECRET = derive("CRAWL_GATEWAY_SECRET");

const write = (path, content, mode) => writeFileSync(path, content, { mode });
write(
  "/config/secrets.json",
  JSON.stringify({
    BETTER_AUTH_SECRET,
    OPENSEO_OPERATOR_SECRET,
    CRAWL_GATEWAY_SECRET,
  }),
  0o600,
);
write(
  "/gateway-config/secrets.json",
  JSON.stringify({ CRAWL_GATEWAY_SECRET }),
  0o600,
);
if (NGINX_REAL_IP_CONF)
  write("/web-config/real-ip.conf", NGINX_REAL_IP_CONF, 0o644);
console.log("Configuration prepared (secret values omitted).");
