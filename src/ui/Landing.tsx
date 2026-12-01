export function Landing() {
  return (
    <div class="landing stack">
      <div>
        <h1>DashCards</h1>
        <p class="muted">
          Students hold up printed cards; a camera reads every answer at once. Everything is processed on your own devices: no accounts, no
          cloud, no video leaves the camera.
        </p>
      </div>
      <div class="choice">
        <a href="#/teacher">
          <div class="card stack">
            <h2>Teacher laptop</h2>
            <p class="muted">Classes, questions, running a session, the projector view and history.</p>
          </div>
        </a>
        <a href="#/camera">
          <div class="card stack">
            <h2>Camera (phone or iPad)</h2>
            <p class="muted">Put the device on a stand facing the class and pair it with the laptop.</p>
          </div>
        </a>
      </div>
      <p class="small muted">Tip: bookmark the teacher page on your laptop. On the phone, you'll normally open the camera page by scanning the pairing code the laptop shows.</p>
      <p class="small muted">
        DashCards is free software under the GNU AGPL-3.0. <a href="https://github.com/sangularvilue/DashCards">Source code</a>
      </p>
    </div>
  );
}
