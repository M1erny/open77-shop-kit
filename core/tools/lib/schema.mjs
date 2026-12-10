// A small JSON Schema checker with no dependencies: the part of draft 2020-12 the kit's schemas use
// (type (one or a list), required, properties, additionalProperties, items, prefixItems, min/maxItems, minProperties,
// enum, const, oneOf, local $ref, minimum, maximum, exclusiveMinimum, minLength, maxLength, pattern).
// validate(schema, value) answers a list of problems: [] when the value fits.

const typeOf = (v) => (v === null ? "null" : Array.isArray(v) ? "array" : typeof v);

function same(a, b) {
  return JSON.stringify(a) === JSON.stringify(b);
}

function resolve(root, ref) {
  if (!ref.startsWith("#/")) throw new Error(`only local $ref is supported: ${ref}`);
  return ref.slice(2).split("/").reduce((node, key) => node[key], root);
}

function walk(root, schema, value, path, out) {
  if (schema.$ref) return walk(root, resolve(root, schema.$ref), value, path, out);
  const t = typeOf(value);
  if (schema.type) {
    const types = [].concat(schema.type);
    const ok = types.some((want) => (want === "integer" ? Number.isInteger(value) : want === t));
    if (!ok) return out.push(`${path}: expected ${types.join(" or ")}, got ${t}`);
  }
  if ("const" in schema && !same(schema.const, value)) out.push(`${path}: must be ${JSON.stringify(schema.const)}`);
  if (schema.enum && !schema.enum.some((e) => same(e, value))) out.push(`${path}: must be one of ${schema.enum.join(", ")}`);
  if (schema.oneOf) {
    const passing = schema.oneOf.filter((s) => walk(root, s, value, path, []).length === 0).length;
    if (passing !== 1) out.push(`${path}: matches ${passing} of the allowed forms, needs exactly 1`);
  }
  if (t === "number") {
    if (schema.minimum !== undefined && value < schema.minimum) out.push(`${path}: below ${schema.minimum}`);
    if (schema.maximum !== undefined && value > schema.maximum) out.push(`${path}: above ${schema.maximum}`);
    if (schema.exclusiveMinimum !== undefined && value <= schema.exclusiveMinimum) out.push(`${path}: must be more than ${schema.exclusiveMinimum}`);
  }
  if (t === "string") {
    if (schema.minLength !== undefined && value.length < schema.minLength) out.push(`${path}: shorter than ${schema.minLength}`);
    if (schema.maxLength !== undefined && value.length > schema.maxLength) out.push(`${path}: longer than ${schema.maxLength}`);
    if (schema.pattern && !new RegExp(schema.pattern, "u").test(value)) out.push(`${path}: ${JSON.stringify(value)} does not match ${schema.pattern}`);
  }
  if (t === "array") {
    if (schema.minItems !== undefined && value.length < schema.minItems) out.push(`${path}: fewer than ${schema.minItems} items`);
    if (schema.maxItems !== undefined && value.length > schema.maxItems) out.push(`${path}: more than ${schema.maxItems} items`);
    const prefix = schema.prefixItems ?? [];
    value.forEach((item, i) => {
      const s = i < prefix.length ? prefix[i] : schema.items;
      if (s) walk(root, s, item, `${path}[${i}]`, out);
    });
  }
  if (t === "object") {
    for (const key of schema.required ?? []) if (!(key in value)) out.push(`${path}: missing "${key}"`);
    if (schema.minProperties !== undefined && Object.keys(value).length < schema.minProperties) out.push(`${path}: needs at least ${schema.minProperties} keys`);
    for (const [key, item] of Object.entries(value)) {
      if (schema.properties && key in schema.properties) walk(root, schema.properties[key], item, `${path}.${key}`, out);
      else if (schema.additionalProperties === false) out.push(`${path}: unknown key "${key}"`);
      else if (typeof schema.additionalProperties === "object") walk(root, schema.additionalProperties, item, `${path}.${key}`, out);
    }
  }
  return out;
}

export function validate(schema, value) {
  return walk(schema, schema, value, "$", []);
}
