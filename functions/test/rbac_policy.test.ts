import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { describe, it } from "node:test";
import request from "supertest";
import { AccountInputError } from "../src/account_service";
import { rolePermissions } from "../src/authorization_policy";
import { isUserRole, userRoles } from "../src/domain";
import { AuthenticationError } from "../src/auth";
import { endpointAccess } from "../src/endpoint_access";
import { createNotificationApp } from "../src/http_app";
import { UnconfiguredNotificationRepository } from "../src/notification_repository";
import { PrivateRecordAuthorizationError } from "../src/nutrition_record_access_service";
import { PrivacyPreferencesRepository } from "../src/privacy_preferences_repository";
import { SupportChatMessageService } from "../src/support_chat_messages";

// The app hides what a role may not do and the server refuses it. If the two lists differ, people see buttons
// that fail or miss ones they need.
it("Given Flutter and backend roles, when their permission maps are compared, then the grants match", () => {
  const dart = readFileSync("../lib/account/models/role_permissions.dart", "utf8");
  const quoted = (text: string) => [...text.matchAll(/'([a-z_]+)'/g)].map(match => match[1]!);
  const own = quoted(/static const own = \{([\s\S]*?)\};/.exec(dart)![1]!);
  for (const role of userRoles) {
    const section = new RegExp("FitNepRole\\." + role + ": \\{([\\s\\S]*?)\\}").exec(dart)![1]!;
    assert.deepEqual([...new Set([...own, ...quoted(section)])].sort(), [...new Set(rolePermissions[role])].sort());
  }
});
// A new route without a policy would have no permission rule. This finds it before a release. HEAD counts
// too: it can reveal what GET refuses.
it("Given registered backend routes, when policy coverage is checked, then every route including implicit HEAD has a policy", () => {
  const app = createNotificationApp({
    authVerifier: { async verifyIdToken() { throw new Error("This test never authenticates a request."); } },
    notificationRepository: new UnconfiguredNotificationRepository(),
  });
  type Layer = { route?: { path: string; methods: Record<string, boolean> }; handle?: { stack?: Layer[] } };
  let checked = 0;
  const inspect = (layers: Layer[]) => {
    for (const layer of layers) {
      if (layer.route) {
        for (const method of Object.keys(layer.route.methods)) {
          assert(endpointAccess(method.toUpperCase(), layer.route.path), `${method} ${layer.route.path}`);
          if (method === "get") assert(endpointAccess("HEAD", layer.route.path), layer.route.path);
          checked++;
        }
      } else if (layer.handle?.stack) inspect(layer.handle.stack);
    }
  };
  inspect(app._router.stack as Layer[]);
  assert(checked > 30, "Inspect both legacy APIs and the RBAC router.");
});

describe("Given Support Chat messages, when a caller requests global deletion, then every role is denied", () => {
  const tokenApp = (privacyPreferencesRepository?: PrivacyPreferencesRepository) => createNotificationApp({
    authVerifier: {
      async verifyIdToken(token) {
        const unverified = /^unverified-(.+)$/.exec(token)?.[1];
        if (unverified && isUserRole(unverified)) return { uid: token, role: unverified, emailVerified: false };
        if (!isUserRole(token)) throw new AuthenticationError("Invalid token.");
        return { uid: token, role: token, emailVerified: true };
      },
    },
    notificationRepository: new UnconfiguredNotificationRepository(),
    ...(privacyPreferencesRepository ? { privacyPreferencesRepository } : {}),
  });

  // Older app versions still send these requests. They must find no route, whoever is signed in.
  it("Given any chat role, when legacy or HTTP DELETE requests target messages, then the server rejects them", async () => {
    const app = tokenApp();
    const message = `/support-chat/client/messages/${"a".repeat(64)}`;
    const attempts = [["post", message + "/delete"], ["post", message + "/delete/"], ["post", message.toUpperCase() + "/DELETE"],
      ["delete", message], ["delete", "/support-chat/client/messages"],
      ["delete", "/support-chat/client"]] as const;
    for (const [method, path] of attempts) {
      await request(app)[method](path).send({ scope: "everyone" }).expect(401);
      for (const token of userRoles) for (const scope of ["me", "everyone"]) {
        const refused = await request(app)[method](path).set("Authorization", `Bearer ${token}`).send({ scope });
        assert.equal(refused.status, 404, `${token} ${method} ${path}`);
        assert.deepEqual(refused.body, { error: "Endpoint not found." });
      }
    }
  });

  // The refusal must not depend on the message or its state, so the service refuses before it touches the
  // database.
  it("Given any chat role, when it requests deletion for everyone, then the server refuses before reading or writing", async () => {
    let audits = 0;
    const db = new Proxy({}, { get: () => assert.fail("The database must not be used.") });
    const chat = new SupportChatMessageService(db as never, { appendInTransaction: () => String(++audits) });
    for (const role of userRoles) {
      const expected = role === "client" || role === "staff" ? AccountInputError : PrivateRecordAuthorizationError;
      for (const extra of [{}, { scope: "everyone" }, { text: "Bye" }]) {
        await assert.rejects(chat.changeMessage({ uid: "client", role, emailVerified: true }, "client", "a".repeat(64),
          { action: "delete", ...extra }, "request-1"), expected, role);
      }
    }
    assert.equal(audits, 0);
  });
});
