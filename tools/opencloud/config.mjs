// Shared configuration loading for the Open Cloud helpers.
// Reads ~/.config/openui-roblox/secrets.env when present; real env vars win.

import fs from "node:fs";
import os from "node:os";
import path from "node:path";

export const DEFAULT_API_BASE = "https://apis.roblox.com";

export function defaultSecretsPath(env = process.env) {
	return env.ROBLOX_SECRETS_FILE || path.join(os.homedir(), ".config", "openui-roblox", "secrets.env");
}

// Minimal .env parser: KEY=VALUE, optional `export`, optional quotes, # comments.
export function parseEnvText(text) {
	const out = {};
	for (const rawLine of String(text).split(/\r?\n/)) {
		const line = rawLine.trim();
		if (!line || line.startsWith("#")) continue;
		const m = /^(?:export\s+)?([A-Za-z_][A-Za-z0-9_]*)\s*=\s*(.*)$/.exec(line);
		if (!m) continue;
		let value = m[2].trim();
		if (value.startsWith('"')) {
			let end = -1;
			for (let i = 1; i < value.length; i++) {
				if (value[i] === "\\") {
					i++;
					continue;
				}
				if (value[i] === '"') {
					end = i;
					break;
				}
			}
			if (end > 0) {
				value = value.slice(1, end);
				value = value
					.replace(/\\n/g, "\n")
					.replace(/\\r/g, "\r")
					.replace(/\\t/g, "\t")
					.replace(/\\"/g, '"')
					.replace(/\\\\/g, "\\");
			}
		} else if (value.startsWith("'")) {
			const end = value.indexOf("'", 1);
			if (end > 0) value = value.slice(1, end);
		} else {
			// Strip trailing inline comment preceded by whitespace.
			value = value.replace(/\s+#.*$/, "").trim();
		}
		out[m[1]] = value;
	}
	return out;
}

export function loadSecrets(env = process.env, secretsPath = defaultSecretsPath(env)) {
	try {
		if (!fs.existsSync(secretsPath)) return {};
		return parseEnvText(fs.readFileSync(secretsPath, "utf8"));
	} catch {
		return {};
	}
}

// Merge secrets underneath environment variables without mutating process.env.
export function withSecrets(env = process.env) {
	const secrets = loadSecrets(env);
	const merged = { ...secrets };
	for (const [key, value] of Object.entries(env)) {
		if (value !== undefined) merged[key] = value;
	}
	return merged;
}

export function configError(message) {
	const err = new Error(message);
	err.code = "CONFIG_ERROR";
	return err;
}

export function requireConfig(env = process.env) {
	const merged = withSecrets(env);
	const missing = [];
	const apiKey = (merged.ROBLOX_API_KEY || "").trim();
	const universeId = String(merged.ROBLOX_UNIVERSE_ID || "").trim();
	const placeId = String(merged.ROBLOX_PLACE_ID || "").trim();

	if (!apiKey) missing.push("ROBLOX_API_KEY");
	if (!universeId) missing.push("ROBLOX_UNIVERSE_ID");
	if (!placeId) missing.push("ROBLOX_PLACE_ID");

	if (missing.length > 0) {
		throw configError(
			`missing ${missing.join(", ")} (set in the environment or in ~/.config/openui-roblox/secrets.env)`,
		);
	}

	if (!/^\d+$/.test(universeId)) {
		throw configError(`ROBLOX_UNIVERSE_ID must be a numeric universe ID (got ${JSON.stringify(universeId)})`);
	}
	if (!/^\d+$/.test(placeId)) {
		throw configError(`ROBLOX_PLACE_ID must be a numeric place ID (got ${JSON.stringify(placeId)})`);
	}

	const apiBase = String(merged.ROBLOX_API_BASE || DEFAULT_API_BASE).trim().replace(/\/+$/, "");
	return {
		apiKey,
		universeId,
		placeId,
		apiBase: apiBase || DEFAULT_API_BASE,
		raw: merged,
	};
}
