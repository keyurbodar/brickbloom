--!strict
-- spec/fixtures/1.0/library.json, decoded with key order kept.
local fs = require("@lune/fs")
local Json = require("../../src/OpenUI/lang/json")
local spec = Json.decode(fs.readFile("tests/fixtures/1.0/library.json"))
return {
	spec = spec,
	schema = spec.schema,
	root = spec.root :: string,
}
