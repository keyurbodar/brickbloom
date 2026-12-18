// Merge a game's declared server actions into a Brickbloom library spec.
//
// The game action file shape is:
//   { "actions": { "Buy": { "params": { "itemId": "string", "quantity?": "number" },
//                           "description": "..." } } }
//
// mergeGameActions() returns a new spec with the actions added to both the
// prompt-facing top-level `actions` list (signature + description) and the
// parser-facing `schema.actions` JSON Schema map.

function normalizeParamType(type, actionName, paramName) {
  if (typeof type === "string") {
    const trimmed = type.trim();
    if (trimmed === "string" || trimmed === "number" || trimmed === "boolean" ||
        trimmed === "integer" || trimmed === "any" || trimmed === "unknown") {
      return {
        schema: trimmed === "any" || trimmed === "unknown" ? {} : { type: trimmed },
        label: trimmed,
      };
    }
    throw new Error(
      `[mergeGameActions] action "${actionName}" param "${paramName}" has unsupported type "${type}"`,
    );
  }
  if (Array.isArray(type)) {
    return {
      schema: { enum: type },
      label: type.map((v) => JSON.stringify(v)).join(" | "),
    };
  }
  if (type && typeof type === "object") {
    return {
      schema: { ...type },
      label: typeof type.type === "string" ? type.type : "any",
    };
  }
  throw new Error(
    `[mergeGameActions] action "${actionName}" param "${paramName}" must declare a type`,
  );
}

function buildGameAction(name, def) {
  if (!name || !/^[A-Za-z_][A-Za-z0-9_]*$/.test(name) || !/^[A-Z]/.test(name)) {
    throw new Error(
      `[mergeGameActions] action name "${name}" must be a valid identifier starting with an uppercase letter`,
    );
  }
  const definition = def && typeof def === "object" ? def : {};
  const params = definition.params && typeof definition.params === "object"
    ? definition.params
    : {};
  const properties = {};
  const required = [];
  const signatureParams = [];

  for (const [rawName, rawType] of Object.entries(params)) {
    const optional = rawName.endsWith("?");
    const paramName = optional ? rawName.slice(0, -1) : rawName;
    if (!paramName || !/^[A-Za-z_][A-Za-z0-9_]*$/.test(paramName)) {
      throw new Error(
        `[mergeGameActions] action "${name}" has invalid param name "${rawName}"`,
      );
    }
    const { schema, label } = normalizeParamType(rawType, name, paramName);
    properties[paramName] = schema;
    if (!optional) required.push(paramName);
    signatureParams.push(`${paramName}${optional ? "?" : ""}: ${label}`);
  }

  const description = typeof definition.description === "string"
    ? definition.description
    : "";
  const paramsSchema = {
    type: "object",
    properties,
    ...(required.length ? { required } : {}),
  };

  return {
    prompt: {
      signature: `${name}(${signatureParams.join(", ")})`,
      description,
    },
    schema: {
      description,
      params: paramsSchema,
    },
  };
}

/**
 * Merge a game's declared actions into a library spec without mutating it.
 * @param {object} spec Brickbloom LibrarySpec (with top-level actions and schema.actions)
 * @param {object} gameActions Parsed game actions file, or its `actions` map
 * @returns {object} A new spec including the game actions
 */
export function mergeGameActions(spec, gameActions) {
  const declarations =
    gameActions && typeof gameActions === "object" && "actions" in gameActions
      ? gameActions.actions
      : gameActions;
  if (!declarations || typeof declarations !== "object" || Array.isArray(declarations)) {
    throw new Error("[mergeGameActions] game actions must be an object with an \"actions\" map");
  }

  const promptActions = { ...(spec.actions ?? {}) };
  const schemaActions = { ...(spec.schema?.actions ?? {}) };
  for (const [name, def] of Object.entries(declarations)) {
    const merged = buildGameAction(name, def);
    promptActions[name] = merged.prompt;
    schemaActions[name] = merged.schema;
  }

  return {
    ...spec,
    actions: promptActions,
    ...(spec.schema ? { schema: { ...spec.schema, actions: schemaActions } } : {}),
  };
}
