import { describe, expect, it } from "vitest";
import { toModelMessage } from "../src/stored-message";

describe("toModelMessage", () => {
  it("turns a stored follow-up into the model's message plus context line", () => {
    const stored =
      ']]>openui:content\nTell me more\n]]>openui:context\n["User clicked: Tell me more",{},{"itemId":"iron_sword"}]';
    expect(toModelMessage({ role: "user", content: stored })).toEqual({
      role: "user",
      content:
        'Tell me more\ncontext and form values = ["User clicked: Tell me more",{},{"itemId":"iron_sword"}]',
    });
  });

  it("handles a stored turn with no message text", () => {
    const stored = ']]>openui:context\n["User clicked: "]';
    expect(toModelMessage({ role: "user", content: stored }).content).toBe(
      'context and form values = ["User clicked: "]',
    );
  });

  it("keeps only the content of a marked assistant turn", () => {
    const stored = ']]>openui:content?library=x\nroot = Text("hi")\n]]>openui:context\n{}\n]]>openui:end';
    expect(toModelMessage({ role: "assistant", content: stored })).toEqual({
      role: "assistant",
      content: 'root = Text("hi")',
    });
  });

  it("passes plain turns through unchanged", () => {
    const plain = { role: "user", content: "what sword should I buy?" };
    expect(toModelMessage(plain)).toBe(plain);
  });
});
