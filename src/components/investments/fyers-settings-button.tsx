"use client";

import { useRouter } from "next/navigation";

export function FyersSettingsButton() {
  const router = useRouter();

  return (
    <button
      type="button"
      className="market-action"
      onClick={() => router.push("/dashboard?view=settings")}
    >
      Connect FYERS
    </button>
  );
}
