import assert from "node:assert/strict";
import { test } from "node:test";
import { greeting, isRisky } from "./lib.ts";

test("greeting uses the name", () => {
  assert.equal(greeting("Ada"), "Hello, Ada!");
  assert.equal(greeting("  "), "Hello, world!");
});

test("isRisky flags rm -rf /", () => {
  assert.equal(isRisky("rm -rf /"), true);
  assert.equal(isRisky("rm -rf ./build"), false);
});
