const api = async (url, options = {}) => {
  const res = await fetch(url, {
    headers: { "Content-Type": "application/json" },
    ...options,
  });
  const data = await res.json();
  if (!res.ok) throw new Error(data.detail || "Request failed");
  return data;
};

const showToast = (msg, isError = false) => {
  const el = document.getElementById("toast");
  el.textContent = msg;
  el.className = `toast ${isError ? "err" : "ok"}`;
  clearTimeout(window._toastTimer);
  window._toastTimer = setTimeout(() => el.classList.add("hidden"), 4500);
};

const fmtMoney = (n) => `${Number(n || 0).toLocaleString("en-US", { minimumFractionDigits: 2 })} EGP`;
const fmtTime = (iso) => (iso ? iso.replace("T", " ").slice(0, 19) : "");

const openModal = (title, html) => {
  document.getElementById("modal-title").textContent = title;
  document.getElementById("modal-content").innerHTML = html;
  document.getElementById("modal-overlay").classList.remove("hidden");
};
const closeModal = () => document.getElementById("modal-overlay").classList.add("hidden");

// -------------------- Tabs --------------------
document.querySelectorAll(".tab").forEach((btn) => {
  btn.addEventListener("click", () => {
    document.querySelectorAll(".tab").forEach((b) => b.classList.remove("active"));
    document.querySelectorAll(".panel").forEach((p) => p.classList.remove("active"));
    btn.classList.add("active");
    document.getElementById(`tab-${btn.dataset.tab}`).classList.add("active");

    if (btn.dataset.tab === "dashboard") loadDashboard();
    if (btn.dataset.tab === "bookings") { loadBookings(); loadGuestsDropdown(); loadServicesDropdown(); }
    if (btn.dataset.tab === "rooms") { loadRooms(); loadGuestsTable(); }
    if (btn.dataset.tab === "lab") loadLabLogs();
  });
});

// -------------------- Health & Dashboard --------------------
async function checkHealth() {
  const pill = document.getElementById("db-status");
  try {
    const info = await api("/api/health");
    pill.textContent = `Connected: ${info.server_name} / ${info.database_name}`;
    pill.className = "status-pill ok";
  } catch (e) {
    pill.textContent = "SQL Server Disconnected";
    pill.className = "status-pill err";
  }
}

function renderBars(elId, rows, labelFn, valueFn, maxVal, colorClass = "") {
  const el = document.getElementById(elId);
  if (!rows || !rows.length) {
    el.innerHTML = `<div class="muted">No data yet.</div>`;
    return;
  }
  const max = maxVal || Math.max(...rows.map(valueFn), 1);
  el.innerHTML = rows
    .map((r) => {
      const val = valueFn(r);
      const pct = Math.max(4, Math.round((val / max) * 100));
      return `
        <div class="bar-row">
          <div class="bar-meta"><span>${labelFn(r)}</span><span>${val.toLocaleString("en-US")}</span></div>
          <div class="bar-track"><div class="bar-fill ${colorClass}" style="width:${pct}%"></div></div>
        </div>`;
    })
    .join("");
}

async function loadDashboard() {
  try {
    const data = await api("/api/dashboard");
    const { kpis, recent_logs } = data;
    document.getElementById("kpi-grid").innerHTML = `
      <div class="kpi-card">
        <div class="kpi-label">Occupancy Rate</div>
        <div class="kpi-value">${kpis.occupancy_rate_pct}%</div>
        <div class="muted">${kpis.occupied_rooms} occupied / ${kpis.total_rooms} total</div>
      </div>
      <div class="kpi-card">
        <div class="kpi-label">Available Rooms</div>
        <div class="kpi-value">${kpis.available_rooms}</div>
        <div class="muted">${kpis.maintenance_rooms} in maintenance</div>
      </div>
      <div class="kpi-card">
        <div class="kpi-label">Active Bookings</div>
        <div class="kpi-value">${kpis.active_bookings}</div>
        <div class="muted">Confirmed + Checked-In</div>
      </div>
      <div class="kpi-card">
        <div class="kpi-label">Collected Revenue</div>
        <div class="kpi-value">${fmtMoney(kpis.total_revenue)}</div>
        <div class="muted">From Paid Transactions</div>
      </div>
    `;

    renderBars("chart-status", data.status_distribution, (r) => r.status, (r) => r.booking_count, 0, "");
    renderBars(
      "chart-occupancy",
      data.occupancy_by_type,
      (r) => `${r.type_name} (${r.occupied_rooms}/${r.total_rooms})`,
      (r) => (r.total_rooms ? Math.round((r.occupied_rooms / r.total_rooms) * 100) : 0),
      100,
      "amber"
    );
    renderBars("chart-revenue", data.revenue_by_method, (r) => `${r.payment_method} (${r.tx_count} tx)`, (r) => r.total_revenue, 0, "green");

    document.getElementById("dashboard-logs").innerHTML = recent_logs
      .map(
        (l) => `
        <tr>
          <td>#${l.log_id}</td>
          <td><span class="badge badge-${l.event_type}">${l.event_type}</span></td>
          <td>${l.table_name}</td>
          <td>${l.record_id ?? "-"}</td>
          <td>${l.details}</td>
          <td>${fmtTime(l.created_at)}</td>
        </tr>`
      )
      .join("");
  } catch (e) {
    showToast(e.message, true);
  }
}

// -------------------- Bookings --------------------
async function loadGuestsDropdown() {
  const guests = await api("/api/guests");
  document.getElementById("bk-guest").innerHTML = guests
    .map((g) => `<option value="${g.guest_id}">${g.full_name} (${g.national_id})</option>`)
    .join("");
}

async function loadServicesDropdown() {
  const services = await api("/api/services");
  document.getElementById("svc-id").innerHTML = services
    .map((s) => `<option value="${s.service_id}">${s.service_name} — ${fmtMoney(s.unit_price)}</option>`)
    .join("");
}

async function findAvailableRooms() {
  const checkIn = document.getElementById("bk-checkin").value;
  const checkOut = document.getElementById("bk-checkout").value;
  if (!checkIn || !checkOut) return showToast("Select check-in and check-out dates first.", true);
  try {
    const rooms = await api(`/api/rooms/available?check_in=${checkIn}&check_out=${checkOut}`);
    const select = document.getElementById("bk-room");
    if (!rooms.length) {
      select.innerHTML = `<option value="">No rooms available for these dates</option>`;
      return showToast("No available rooms for selected dates.", true);
    }
    select.innerHTML = rooms
      .map(
        (r) =>
          `<option value="${r.room_id}">Room ${r.room_number} — ${r.type_name} (${fmtMoney(r.estimated_total)} total)</option>`
      )
      .join("");
    showToast(`Found ${rooms.length} available rooms.`);
  } catch (e) {
    showToast(e.message, true);
  }
}

async function loadBookings() {
  try {
    const status = document.getElementById("bk-status-filter").value;
    const search = document.getElementById("bk-search").value.trim();
    const qs = new URLSearchParams();
    if (status && status !== "ALL") qs.set("status", status);
    if (search) qs.set("search", search);

    const rows = await api(`/api/bookings?${qs.toString()}`);
    document.getElementById("bookings-body").innerHTML = rows
      .map(
        (b) => `
        <tr>
          <td>#${b.booking_id}</td>
          <td><strong>${b.guest_name}</strong><br><span class="muted">${b.phone}</span></td>
          <td>Room ${b.room_number}<br><span class="muted">${b.room_type}</span></td>
          <td>${b.check_in_date} &rarr; ${b.check_out_date}<br><span class="muted">${b.nights} nights</span></td>
          <td><span class="badge badge-${b.status}">${b.status}</span></td>
          <td>${fmtMoney(b.grand_total)}<br><span class="muted">Svc: ${fmtMoney(b.services_total)}</span></td>
          <td>Paid: ${fmtMoney(b.paid_amount)}<br><span class="muted">Due: ${fmtMoney(b.balance_due)}</span></td>
          <td class="action-btns">
            <button class="btn btn-sm" onclick="viewBookingDetails(${b.booking_id})">Details</button>
            ${b.status === "Confirmed" ? `<button class="btn btn-sm" onclick="changeStatus(${b.booking_id}, 'CheckedIn')">Check-In</button>` : ""}
            ${b.status === "CheckedIn" ? `<button class="btn btn-sm" onclick="changeStatus(${b.booking_id}, 'CheckedOut')">Check-Out</button>` : ""}
            ${["Pending", "Confirmed"].includes(b.status) ? `<button class="btn btn-sm" onclick="changeStatus(${b.booking_id}, 'Cancelled')">Cancel</button>` : ""}
          </td>
        </tr>`
      )
      .join("");
  } catch (e) {
    showToast(e.message, true);
  }
}

async function viewBookingDetails(bookingId) {
  try {
    const { booking: b, payments, services } = await api(`/api/bookings/${bookingId}/details`);
    const payRows = payments.length
      ? payments.map((p) => `<tr><td>#${p.payment_id}</td><td>${fmtMoney(p.amount)}</td><td>${p.payment_method}</td><td>${fmtTime(p.paid_at)}</td></tr>`).join("")
      : `<tr><td colspan="4" class="muted">No payments recorded yet.</td></tr>`;
    const svcRows = services.length
      ? services.map((s) => `<tr><td>${s.service_name}</td><td>x${s.quantity}</td><td>${fmtMoney(s.line_total)}</td></tr>`).join("")
      : `<tr><td colspan="3" class="muted">No extra services added.</td></tr>`;

    openModal(
      `Booking #${b.booking_id} — ${b.guest_name}`,
      `
      <p><strong>Room:</strong> ${b.room_number} (${b.room_type}) · <strong>Status:</strong> <span class="badge badge-${b.status}">${b.status}</span></p>
      <p><strong>Dates:</strong> ${b.check_in_date} &rarr; ${b.check_out_date} (${b.nights} nights)</p>
      <p><strong>Grand Total:</strong> ${fmtMoney(b.grand_total)} · <strong>Paid:</strong> ${fmtMoney(b.paid_amount)} · <strong>Balance Due:</strong> ${fmtMoney(b.balance_due)}</p>
      <h4>Payment History</h4>
      <table><thead><tr><th>ID</th><th>Amount</th><th>Method</th><th>Date</th></tr></thead><tbody>${payRows}</tbody></table>
      <h4 style="margin-top:16px">Services</h4>
      <table><thead><tr><th>Service</th><th>Qty</th><th>Total</th></tr></thead><tbody>${svcRows}</tbody></table>
      `
    );
  } catch (e) {
    showToast(e.message, true);
  }
}

async function changeStatus(id, status) {
  if (status === "Cancelled" && !confirm(`Are you sure you want to cancel Booking #${id}?`)) return;
  try {
    await api(`/api/bookings/${id}/status`, {
      method: "PATCH",
      body: JSON.stringify({ status }),
    });
    showToast(`Booking #${id} updated to ${status} (Trigger logged to AuditLog).`);
    loadBookings();
  } catch (e) {
    showToast(e.message, true);
  }
}

document.getElementById("booking-form").addEventListener("submit", async (e) => {
  e.preventDefault();
  try {
    const res = await api("/api/bookings", {
      method: "POST",
      body: JSON.stringify({
        guest_id: Number(document.getElementById("bk-guest").value),
        room_id: Number(document.getElementById("bk-room").value),
        check_in_date: document.getElementById("bk-checkin").value,
        check_out_date: document.getElementById("bk-checkout").value,
        initial_payment: Number(document.getElementById("bk-payment").value || 0),
        payment_method: document.getElementById("bk-method").value,
      }),
    });
    showToast(`Booking #${res.booking_id} created! Total: ${fmtMoney(res.total_amount)} (Attempts: ${res.attempts_used})`);
    loadBookings();
    findAvailableRooms();
  } catch (err) {
    showToast(err.message, true);
  }
});

document.getElementById("service-form").addEventListener("submit", async (e) => {
  e.preventDefault();
  const bookingId = Number(document.getElementById("svc-booking-id").value);
  try {
    await api(`/api/bookings/${bookingId}/services`, {
      method: "POST",
      body: JSON.stringify({
        service_id: Number(document.getElementById("svc-id").value),
        quantity: Number(document.getElementById("svc-qty").value),
      }),
    });
    showToast(`Service added to Booking #${bookingId}.`);
    loadBookings();
  } catch (err) {
    showToast(err.message, true);
  }
});

document.getElementById("payment-form").addEventListener("submit", async (e) => {
  e.preventDefault();
  const bookingId = Number(document.getElementById("pay-booking-id").value);
  try {
    const res = await api(`/api/bookings/${bookingId}/payments`, {
      method: "POST",
      body: JSON.stringify({
        amount: Number(document.getElementById("pay-amount").value),
        payment_method: document.getElementById("pay-method").value,
      }),
    });
    showToast(`Payment #${res.payment_id} recorded! Remaining: ${fmtMoney(res.remaining_balance)}`);
    loadBookings();
  } catch (err) {
    showToast(err.message, true);
  }
});

// -------------------- Rooms & Guests --------------------
let currentRoomFilter = "";
function filterRooms(btn, status) {
  currentRoomFilter = status;
  document.querySelectorAll("[data-room-filter]").forEach((b) => b.classList.remove("active-filter"));
  btn.classList.add("active-filter");
  loadRooms();
}

async function loadRooms() {
  const qs = currentRoomFilter ? `?status=${currentRoomFilter}` : "";
  const rooms = await api(`/api/rooms${qs}`);
  document.getElementById("rooms-grid").innerHTML = rooms
    .map(
      (r) => `
      <div class="room-card">
        <div class="room-top">
          <span class="room-num">Room ${r.room_number}</span>
          <span class="badge badge-${r.status}">${r.status}</span>
        </div>
        <div><strong>${r.type_name}</strong> · Floor ${r.floor_number}</div>
        <div class="muted">${fmtMoney(r.base_price)} / night · Max ${r.max_occupancy} guests</div>
        <div style="margin-top:8px">
          <button class="btn btn-sm" onclick="openEditRoom(${r.room_id}, '${r.room_number}', ${r.floor_number}, '${r.status}')">Edit Room</button>
        </div>
      </div>`
    )
    .join("");
}

function openEditRoom(id, num, floor, status) {
  openModal(
    `Edit Room ${num}`,
    `
    <form class="form-grid" onsubmit="submitEditRoom(event, ${id})">
      <label>Floor Number <input type="number" id="er-floor" min="0" value="${floor}" required /></label>
      <label>Status
        <select id="er-status">
          <option value="Available" ${status === "Available" ? "selected" : ""}>Available</option>
          <option value="Occupied" ${status === "Occupied" ? "selected" : ""}>Occupied</option>
          <option value="Maintenance" ${status === "Maintenance" ? "selected" : ""}>Maintenance</option>
        </select>
      </label>
      <div class="span-2"><button type="submit" class="btn btn-primary">Save Changes</button></div>
    </form>`
  );
}

async function submitEditRoom(e, id) {
  e.preventDefault();
  try {
    await api(`/api/rooms/${id}`, {
      method: "PUT",
      body: JSON.stringify({
        floor_number: Number(document.getElementById("er-floor").value),
        status: document.getElementById("er-status").value,
      }),
    });
    closeModal();
    showToast(`Room #${id} updated.`);
    loadRooms();
  } catch (err) {
    showToast(err.message, true);
  }
}

async function loadGuestsTable() {
  const search = document.getElementById("g-search").value.trim();
  const qs = search ? `?search=${encodeURIComponent(search)}` : "";
  const guests = await api(`/api/guests${qs}`);
  window._guestsCache = guests;
  document.getElementById("guests-body").innerHTML = guests
    .map(
      (g) => `
      <tr>
        <td>#${g.guest_id}</td>
        <td><strong>${g.full_name}</strong><br><span class="muted">${g.phone}</span></td>
        <td>${g.national_id}</td>
        <td class="action-btns">
          <button class="btn btn-sm" onclick="startEditGuest(${g.guest_id})">Edit</button>
          <button class="btn btn-sm" onclick="viewGuestHistory(${g.guest_id}, '${g.full_name.replace(/'/g, "")}')">History</button>
        </td>
      </tr>`
    )
    .join("");
}

function startEditGuest(id) {
  const g = (window._guestsCache || []).find((x) => x.guest_id === id);
  if (!g) return;
  document.getElementById("g-edit-id").value = g.guest_id;
  document.getElementById("g-name").value = g.full_name;
  document.getElementById("g-nid").value = g.national_id;
  document.getElementById("g-phone").value = g.phone;
  document.getElementById("g-email").value = g.email || "";
  document.getElementById("g-nat").value = g.nationality;
  document.getElementById("guest-form-title").textContent = `Edit Guest #${g.guest_id}`;
  document.getElementById("guest-submit-btn").textContent = "Update Guest";
  document.getElementById("guest-cancel-edit").classList.remove("hidden");
}

function resetGuestForm() {
  document.getElementById("guest-form").reset();
  document.getElementById("g-edit-id").value = "";
  document.getElementById("g-nat").value = "Egyptian";
  document.getElementById("guest-form-title").textContent = "Register New Guest";
  document.getElementById("guest-submit-btn").textContent = "Add Guest";
  document.getElementById("guest-cancel-edit").classList.add("hidden");
}

async function viewGuestHistory(id, name) {
  const rows = await api(`/api/guests/${id}/bookings`);
  const body = rows.length
    ? rows.map((b) => `<tr><td>#${b.booking_id}</td><td>Room ${b.room_number}</td><td>${b.check_in_date} &rarr; ${b.check_out_date}</td><td><span class="badge badge-${b.status}">${b.status}</span></td><td>${fmtMoney(b.grand_total)}</td></tr>`).join("")
    : `<tr><td colspan="5" class="muted">No bookings found for this guest.</td></tr>`;
  openModal(
    `Booking History — ${name}`,
    `<table><thead><tr><th>#</th><th>Room</th><th>Dates</th><th>Status</th><th>Total</th></tr></thead><tbody>${body}</tbody></table>`
  );
}

document.getElementById("guest-form").addEventListener("submit", async (e) => {
  e.preventDefault();
  const editId = document.getElementById("g-edit-id").value;
  const payload = {
    full_name: document.getElementById("g-name").value,
    national_id: document.getElementById("g-nid").value,
    phone: document.getElementById("g-phone").value,
    email: document.getElementById("g-email").value || null,
    nationality: document.getElementById("g-nat").value,
  };
  try {
    await api(editId ? `/api/guests/${editId}` : "/api/guests", {
      method: editId ? "PUT" : "POST",
      body: JSON.stringify(payload),
    });
    showToast(editId ? `Guest #${editId} updated.` : "Guest registered successfully.");
    resetGuestForm();
    loadGuestsTable();
  } catch (err) {
    showToast(err.message, true);
  }
});

// -------------------- DBMS Concurrency Lab --------------------
async function runIsolation(mode) {
  const out = document.getElementById("iso-result");
  out.innerHTML = "Running concurrent Writer + Reader sessions on SQL Server (~2.5s)...";
  try {
    const res = await api("/api/lab/isolation-demo", {
      method: "POST",
      body: JSON.stringify({ mode }),
    });
    const badge = res.dirty_read_occurred
      ? `<span class="badge badge-Cancelled">DIRTY READ OCCURRED</span>`
      : `<span class="badge badge-Available">SAFE READ (BLOCKED)</span>`;
    out.innerHTML = `
      <div style="margin-bottom:8px">${badge} <strong>${res.isolation_level}</strong></div>
      <div><strong>Writer Status:</strong> ${res.writer_status} (${res.writer_time_ms} ms)</div>
      <div><strong>Reader Status:</strong> ${res.reader_status} (wait: ${res.reader_wait_ms} ms)</div>
      <div><strong>Temp Uncommitted Price:</strong> ${fmtMoney(res.uncommitted_temp_price)}</div>
      <div><strong>Reader Observed Price:</strong> ${fmtMoney(res.reader_saw_price)}</div>
      <div><strong>Final DB Price After Rollback:</strong> ${fmtMoney(res.final_committed_price)}</div>
      <p class="muted" style="margin:8px 0 0">${res.explanation}</p>
    `;
  } catch (err) {
    out.textContent = `Error: ${err.message}`;
  }
}

async function runDeadlock() {
  const out = document.getElementById("dl-result");
  out.innerHTML = "Launching 2 parallel SQL Server transactions locking Room 101 <-> Room 102 (~2-4s)...";
  try {
    const res = await api("/api/lab/deadlock-demo", { method: "POST" });
    const statusBadge = res.deadlock_detected
      ? `<span class="badge badge-DEADLOCK_DETECTED">DEADLOCK DETECTED &amp; RECOVERED</span>`
      : `<span class="badge badge-Available">NO DEADLOCK</span>`;
    out.innerHTML = `
      <div style="margin-bottom:8px">${statusBadge} <strong>Total time: ${res.elapsed_ms} ms</strong></div>
      ${res.workers
        .map(
          (w) => `
          <div style="padding:10px; margin-top:6px; border:1px solid #e2e8f0; border-radius:8px; background:#fff;">
            <strong>${w.worker}</strong>
            <span class="badge badge-${w.outcome}" style="margin-left:6px">${w.outcome}</span>
            <div class="muted" style="margin-top:4px">
              Error: <code>${w.error_number || "None"}</code> · Attempts used: <strong>${w.attempts_used}</strong>
            </div>
            <div class="muted">${w.message}</div>
          </div>`
        )
        .join("")}
    `;
    loadLabLogs();
  } catch (err) {
    out.textContent = `Error: ${err.message}`;
  }
}

async function loadLabLogs() {
  const logs = await api("/api/audit-log?limit=15");
  document.getElementById("lab-logs").innerHTML = logs
    .map(
      (l) => `
      <tr>
        <td>#${l.log_id}</td>
        <td><span class="badge badge-${l.event_type}">${l.event_type}</span></td>
        <td>${l.table_name}</td>
        <td>${l.details}</td>
        <td>${fmtTime(l.created_at)}</td>
      </tr>`
    )
    .join("");
}

// -------------------- Init --------------------
(function init() {
  const today = new Date().toISOString().slice(0, 10);
  const next = new Date(Date.now() + 3 * 86400000).toISOString().slice(0, 10);
  document.getElementById("bk-checkin").value = today;
  document.getElementById("bk-checkout").value = next;
  checkHealth();
  loadDashboard();
})();