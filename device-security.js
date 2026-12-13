// MY Neighbour shared-browser risk signal.
// This creates a random, resettable browser ID; it does not fingerprint the device.
async function registerCurrentDevice(supabaseClient) {
  try {
    if (!window.crypto || !window.crypto.subtle) return { skipped: true };
    const { data: sessionData } = await supabaseClient.auth.getSession();
    if (!sessionData || !sessionData.session) return { skipped: true };

    const storageKey = "myNeighbourDeviceId";
    let deviceId = localStorage.getItem(storageKey);
    if (!deviceId) {
      const bytes = new Uint8Array(16);
      window.crypto.getRandomValues(bytes);
      deviceId = Array.from(bytes, byte => byte.toString(16).padStart(2, "0")).join("");
      localStorage.setItem(storageKey, deviceId);
    }

    const digest = await window.crypto.subtle.digest(
      "SHA-256",
      new TextEncoder().encode(deviceId)
    );
    const deviceHash = Array.from(new Uint8Array(digest), byte => byte.toString(16).padStart(2, "0")).join("");
    const { data, error } = await supabaseClient.functions.invoke("register-device", {
      body: { action: "register", device_hash: deviceHash }
    });
    if (error) throw error;
    return data;
  } catch (error) {
    console.warn("MY Neighbour device risk signal was not recorded:", error);
    return { skipped: true };
  }
}
