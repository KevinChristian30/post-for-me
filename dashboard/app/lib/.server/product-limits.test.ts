import { describe, expect, it, vi } from "vitest";
import type { SupabaseClient } from "@supabase/supabase-js";
import type { Database } from "./database.types";
import { resolveProductLimits } from "./product-limits";

describe("vendored dashboard catalog contract", () => {
  const plan = {
    code: "test",
    version: "v1",
    credits: 1234,
    x_credits: 17,
    x_link_credits: 2,
  };
  function db(error: Error | null = null, row: typeof plan | null = plan) {
    const single = vi.fn(async () => ({ data: row, error }));
    const builder = { single, eq: vi.fn(() => builder) };
    const from = vi.fn(() => ({ select: () => builder }));
    return {
      client: { from } as unknown as SupabaseClient<Database>,
      eq: builder.eq,
    };
  }
  it("resolves codes, not numeric metadata", async () => {
    const { client, eq } = db();
    expect(
      await resolveProductLimits(client, {
        limit_code: "test",
        quickstart_x_post_limit: "999",
      }),
    ).toEqual(plan);
    expect(eq).toHaveBeenCalledWith("code", "test");
    expect(eq).toHaveBeenCalledWith("version", "v1");
  });
  it("rejects an unknown version without falling back to v1", async () => {
    const { client, eq } = db(null, null);
    await expect(
      resolveProductLimits(client, {
        limit_code: "test",
        limit_version_key: "v2",
      }),
    ).rejects.toThrow("test/v2");
    expect(eq).toHaveBeenCalledWith("version", "v2");
    expect(eq).not.toHaveBeenCalledWith("version", "v1");
  });
  it.each(["", " v2", "v2 "])("rejects an invalid version %j", async (version) => {
    await expect(
      resolveProductLimits(db().client, {
        limit_code: "test",
        limit_version_key: version,
      }),
    ).rejects.toThrow("limit_version_key");
  });
  it.each([{}, { limit_code: "" }, { limit_code: " test" }] as Record<
    string,
    string
  >[])("rejects missing/invalid codes", async (metadata) => {
    await expect(resolveProductLimits(db().client, metadata)).rejects.toThrow(
      "limit_code",
    );
  });
  it("never turns unknown codes or database failures into unlimited usage", async () => {
    await expect(
      resolveProductLimits(db(new Error("unknown code")).client, {
        limit_code: "test",
      }),
    ).rejects.toThrow("unknown code");
  });
});
