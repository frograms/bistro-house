import { describe, expect, it } from "vitest";

import { getPublishCheckLabel } from "./index";

describe("getPublishCheckLabel", () => {
  it("publish-check를 반환한다", () => {
    expect(getPublishCheckLabel()).toBe("publish-check");
  });
});
