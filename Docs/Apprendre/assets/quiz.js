// <div class="quiz" data-answer="2"><p>Question</p><button>…</button>…<div class="why">…</div></div>
document.querySelectorAll(".quiz").forEach(q => {
  const buttons = [...q.querySelectorAll("button")];
  buttons.forEach((b, i) => b.addEventListener("click", () => {
    if (q.classList.contains("done")) return;
    const right = i === Number(q.dataset.answer);
    b.classList.add(right ? "ok" : "ko");
    if (!right) buttons[Number(q.dataset.answer)].classList.add("ok");
    q.classList.add("done");
  }));
});
