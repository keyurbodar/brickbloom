// Tiny Open Cloud HTTP client built on Node's global fetch (no dependencies).

export class ApiError extends Error {
	constructor(message, { status, statusText, body, method, url, retryAfterMs } = {}) {
		super(message);
		this.name = "ApiError";
		this.status = status;
		this.statusText = statusText;
		this.body = body;
		this.method = method;
		this.url = url;
		this.retryAfterMs = retryAfterMs ?? null;
	}
}

export class OpenCloudClient {
	constructor({ apiBase, apiKey, fetchImpl = globalThis.fetch }) {
		if (!apiBase) throw new Error("apiBase is required");
		if (!apiKey) throw new Error("apiKey is required");
		if (typeof fetchImpl !== "function") throw new Error("fetchImpl is required");
		this.apiBase = String(apiBase).replace(/\/+$/, "");
		this.apiKey = apiKey;
		this.fetchImpl = fetchImpl;
	}

	async request(method, path, { headers = {}, body, label } = {}) {
		const url = `${this.apiBase}${path.startsWith("/") ? path : `/${path}`}`;
		const finalHeaders = {
			"x-api-key": this.apiKey,
			...(headers || {}),
		};
		let finalBody = body;
		if (finalBody !== undefined && finalBody !== null && !(finalBody instanceof Uint8Array) && typeof finalBody !== "string") {
			finalBody = JSON.stringify(finalBody);
			if (!hasHeader(finalHeaders, "content-type")) finalHeaders["content-type"] = "application/json";
		}
		if (typeof finalBody === "string" && !hasHeader(finalHeaders, "content-type")) {
			finalHeaders["content-type"] = "application/json";
		}

		let response;
		try {
			response = await this.fetchImpl(url, { method, headers: finalHeaders, body: finalBody });
		} catch (err) {
			throw new Error(`${label || method} ${path} failed: ${err?.message || err}`);
		}

		const text = await response.text();
		let parsed;
		let parseFailed = false;
		if (text) {
			try {
				parsed = JSON.parse(text);
			} catch {
				parseFailed = true;
				parsed = text;
			}
		}

		if (!response.ok) {
			const detail = typeof parsed === "string" ? parsed : JSON.stringify(parsed);
			const snippet = detail && detail.length > 600 ? `${detail.slice(0, 600)}...` : detail;
			throw new ApiError(
				`${label || method} ${path} failed with HTTP ${response.status}${response.statusText ? ` ${response.statusText}` : ""}${snippet ? `: ${snippet}` : ""}`,
				{
					status: response.status,
					statusText: response.statusText,
					body: parsed,
					method,
					url,
					retryAfterMs: parseRetryAfterMs(response.headers),
				},
			);
		}

		if (parseFailed && text) {
			throw new Error(`${label || method} ${path} returned non-JSON response: ${text.slice(0, 200)}`);
		}
		return parsed;
	}
}

function hasHeader(headers, name) {
	const lower = name.toLowerCase();
	for (const key of Object.keys(headers)) {
		if (key.toLowerCase() === lower) return true;
	}
	return false;
}

export function parseRetryAfterMs(headers) {
	const raw = headers?.get?.("retry-after");
	if (!raw) return null;
	const seconds = Number(raw);
	if (Number.isFinite(seconds) && seconds >= 0) return Math.round(seconds * 1000);
	const date = Date.parse(raw);
	if (Number.isFinite(date)) return Math.max(0, date - Date.now());
	return null;
}
