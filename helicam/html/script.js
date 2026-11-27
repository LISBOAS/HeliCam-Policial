const COMPASS_LABELS = {
    0: "N", 45: "NE", 90: "E", 135: "SE",
    180: "S", 225: "SW", 270: "W", 315: "NW"
};

function buildCompassStrip() {
    const strip = document.getElementById("compass-strip");
    if (!strip) return;
    strip.innerHTML = "";

    // Duas voltas para permitir rolagem contínua
    for (let cycle = 0; cycle < 2; cycle++) {
        for (let deg = 0; deg < 360; deg += 5) {
            const item = document.createElement("div");
            const isMajor = deg % 15 === 0;
            item.className = "compass-tick-item" + (isMajor ? " major" : "");

            const line = document.createElement("div");
            line.className = "compass-tick-line";
            item.appendChild(line);

            if (COMPASS_LABELS[deg]) {
                const lbl = document.createElement("span");
                lbl.textContent = COMPASS_LABELS[deg];
                item.appendChild(lbl);
            }

            strip.appendChild(item);
        }
    }
}

function updateCompass(heading) {
    const norm = ((Number(heading) % 360) + 360) % 360;
    const degEl = document.getElementById("compass-readout");
    const strip = document.getElementById("compass-strip");
    if (degEl) {
        degEl.textContent = `${String(Math.round(norm)).padStart(3, "0")}°T`;
    }
    if (strip) {
        // Cada 5 graus = 12px; centro da viewport de 240px fica em 120px
        const pxPerDeg = 12 / 5;
        const offset = 120 - (norm * pxPerDeg);
        strip.style.transform = `translateX(${offset}px)`;
    }
}

function updateGauges(pitch, yaw) {
    const p = Number(pitch) || 0;
    const y = ((Number(yaw) % 360) + 360) % 360;

    const pitchHand = document.getElementById("pitch-hand");
    const yawHand = document.getElementById("yaw-hand");
    const pitchVal = document.getElementById("pitch-val");
    const yawVal = document.getElementById("yaw-val");

    if (pitchHand) pitchHand.style.transform = `rotate(${p}deg)`;
    if (yawHand) yawHand.style.transform = `rotate(${y}deg)`;
    if (pitchVal) pitchVal.textContent = `${Math.round(p)}°`;
    if (yawVal) yawVal.textContent = `${Math.round(y)}°`;
}

buildCompassStrip();

window.addEventListener("message", function(event) {
    const data = event.data;
    const container = document.getElementById("flir-container");

    if (data.type === "openFlir") {
        container.style.display = "block";
    } else if (data.type === "closeFlir") {
        container.style.display = "none";
        document.getElementById("track-box").style.display = "none";
        document.getElementById("lock-status").textContent = "LOCK NONE";
    } else if (data.type === "updateVision") {
        document.getElementById("vision-mode").textContent = data.text || "HDEO";
    } else if (data.type === "toggleLight") {
        const lightEl = document.getElementById("light-status-inline");
        if (lightEl) {
            const tag = data.active ? (data.lockedOnTarget ? "LIGHT LOCK" : "LIGHT ON") : "LIGHT OFF";
            lightEl.textContent = tag;
        }
    } else if (data.type === "updateLock") {
        const trackBox = document.getElementById("track-box");
        const lockLabel = document.getElementById("lock-status");
        if (data.locked) {
            trackBox.style.display = "block";
            lockLabel.textContent = `LOCK ${data.plate || "TARGET"}`;
            if (data.plate) document.getElementById("veh-plate").textContent = data.plate;
            if (data.hash) document.getElementById("veh-hash").textContent = data.hash;
        } else {
            trackBox.style.display = "none";
            lockLabel.textContent = "LOCK NONE";
            document.getElementById("veh-plate").textContent = "---";
            document.getElementById("veh-hash").textContent = "---";
        }
    } else if (data.type === "updateTargetInfo") {
        if (data.plate) {
            document.getElementById("veh-plate").textContent = data.plate;
            document.getElementById("lock-status").textContent = `LOCK ${data.plate}`;
        }
        if (data.hash) document.getElementById("veh-hash").textContent = data.hash;
    } else if (data.type === "updateTelemetry") {
        document.getElementById("unit-title").textContent = data.unit || "POLICE AIR SUPPORT UNIT";
        document.getElementById("cam-street").textContent = data.camStreet || "---";
        document.getElementById("target-street").textContent = data.targetStreet || "---";
        document.getElementById("spd-val").textContent = `${data.spd ?? 0} KTS`;
        document.getElementById("hdg-val").textContent = `${String(data.hdg ?? 0).padStart(3, "0")} °T`;
        document.getElementById("alt-val").textContent = `${data.alt ?? 0} FT`;
        document.getElementById("tgt-spd-val").textContent = data.tgtSpd !== undefined ? `${data.tgtSpd} KTS` : "--- KTS";
        document.getElementById("tgt-hdg-val").textContent = data.tgtHdg !== undefined ? `${String(data.tgtHdg).padStart(3, "0")} °T` : "--- °T";
        document.getElementById("elv-val").textContent = `${data.elv ?? 0} FT`;
        document.getElementById("slt-val").textContent = `${data.rng ?? 0} M`;
        document.getElementById("radius-val").textContent = `${data.radius ?? "8.0"} M`;
        document.getElementById("fov-val").textContent = `${data.fov ?? 45}°`;

        if (data.dateStr) document.getElementById("date-val").textContent = data.dateStr;
        if (data.timeStr) document.getElementById("time-val").textContent = data.timeStr;

        const lightEl = document.getElementById("light-status-inline");
        if (lightEl) {
            lightEl.textContent = data.lightOn ? (data.lightLocked ? "LIGHT LOCK" : "LIGHT ON") : "LIGHT OFF";
        }

        updateCompass(data.camHeading ?? data.hdg ?? 0);
        updateGauges(data.pitch ?? 0, data.yaw ?? 0);
    }
});