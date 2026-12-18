// Stored chat turns use the OpenUI reference format (spec prompt.md 6.3):
//
//   ]]>openui:content
//   <message text>
//   ]]>openui:context
//   ["User clicked: <message>", <formState>, <context?>]
//
// The model never sees marker lines. A user turn becomes "<message>\ncontext and form
// values = <json>"; any other turn keeps only its content section.

const MARKER = "]]>openui:";

type ChatMessage = { role: string; content: string };

function split(content: string): { body: string; context: string | undefined } | undefined {
  if (!content.includes(MARKER)) return undefined;
  const body: string[] = [];
  const context: string[] = [];
  let section: "content" | "context" | "other" = "content";
  for (const line of content.split("\n")) {
    if (line.startsWith(MARKER)) {
      const name = line.slice(MARKER.length).split("?")[0];
      section = name === "content" ? "content" : name === "context" ? "context" : "other";
      continue;
    }
    if (section === "content") body.push(line);
    else if (section === "context") context.push(line);
  }
  const contextText = context.join("\n").trim();
  return { body: body.join("\n"), context: contextText === "" ? undefined : contextText };
}

export function toModelMessage(message: ChatMessage): ChatMessage {
  const parts = split(message.content);
  if (parts === undefined) return message;
  if (message.role === "user" && parts.context !== undefined) {
    const lead = parts.body === "" ? "" : `${parts.body}\n`;
    return { role: message.role, content: `${lead}context and form values = ${parts.context}` };
  }
  return { role: message.role, content: parts.body };
}
