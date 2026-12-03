#!/usr/bin/env python3
"""
MedDay Flow On-Device PyTorch Training & Data-Variation Pipeline.

Generates 24,000 NLP task samples (with 6 automated variation transforms) and
16,000 multi-chronotype behavioral/adherence samples, trains:
  1. TaskMultiTaskNet (Category, Priority, Duration)
  2. TaskBehavioralNet (DeferralRisk, BestBucket)
  3. AdherenceDropOffNet (MissRisk)
and exports compact rounded JSON weights into assets/ml/.
"""

import json
import math
import os
import random
import re
from collections import Counter
from pathlib import Path
from typing import Dict, List, Tuple

import numpy as np
import torch
import torch.nn as nn
from torch.utils.data import DataLoader, TensorDataset

SEED = 42
random.seed(SEED)
np.random.seed(SEED)
torch.manual_seed(SEED)

CATEGORIES = ["Work", "Personal", "Finance", "Health", "Study", "Home"]
PRIORITIES = ["Low", "Medium", "High"]
BUCKETS = ["Morning", "Afternoon", "Evening", "Night"]

DOMAIN_SEEDS: Dict[str, List[str]] = {
    "Work": [
        "prepare quarterly slides",
        "review pull request",
        "send project status email",
        "team standup meeting",
        "update sprint roadmap",
        "draft client proposal",
        "debug production issue",
        "sync with design team",
        "write architecture doc",
        "finalize Q4 budget deck",
    ],
    "Personal": [
        "call mom",
        "pick up dry cleaning",
        "buy birthday gift",
        "book haircut appointment",
        "plan weekend trip",
        "renew passport",
        "pack travel bag",
        "meet friend for coffee",
        "drop off package at post office",
        "organize photo album",
    ],
    "Finance": [
        "pay electricity bill",
        "file tax return",
        "review credit card statement",
        "transfer rent payment",
        "check bank balance",
        "submit expense reimbursement",
        "pay water utility invoice",
        "rebalance investment portfolio",
        "cancel unused subscription",
        "renew car insurance",
    ],
    "Health": [
        "schedule dentist checkup",
        "refill prescription at pharmacy",
        "go for morning run",
        "book annual physical exam",
        "stretch and mobility workout",
        "pick up vitamins",
        "log blood pressure reading",
        "drink water and walk",
        "therapy session",
        "eye doctor appointment",
    ],
    "Study": [
        "read chapter 4 textbook",
        "practice coding algorithms",
        "review lecture notes",
        "complete homework assignment",
        "study for biology exam",
        "watch machine learning tutorial",
        "write research paper outline",
        "flashcards vocabulary practice",
        "solve calculus problem set",
        "summarize journal article",
    ],
    "Home": [
        "buy groceries and milk",
        "clean kitchen sink",
        "take out trash and recycling",
        "vacuum living room",
        "water indoor plants",
        "fix leaky bathroom faucet",
        "do laundry and fold clothes",
        "replace air filter",
        "meal prep for the week",
        "organize garage shelf",
    ],
}

SYNONYMS = {
    "prepare": ["draft", "create", "build", "make"],
    "review": ["check", "audit", "inspect", "look over"],
    "send": ["email", "forward", "dispatch"],
    "meeting": ["sync", "call", "huddle"],
    "buy": ["purchase", "grab", "pick up", "get"],
    "pay": ["settle", "clear", "submit"],
    "clean": ["wash", "tidy", "scrub"],
    "study": ["revise", "practice", "learn"],
    "schedule": ["book", "arrange", "set up"],
}

SHORTHAND = {
    "tomorrow": "tmrw",
    "meeting": "mtg",
    "appointment": "appt",
    "prescription": "rx",
    "doctor": "doc",
    "account": "acct",
    "homework": "hw",
    "email": "msg",
}

URGENCY_CUES = ["urgent", "asap", "before 5pm", "critical", "immediately", "today"]
LOW_CUES = ["whenever", "eventually", "someday", "no rush", "optional"]


def load_keras_seed_tokens() -> List[str]:
    """Loads verified text tokens from keras.datasets.reuters / imdb with safe fallback."""
    tokens: List[str] = []
    try:
        from tensorflow.keras.datasets import imdb, reuters  # type: ignore

        word_index_r = reuters.get_word_index()
        word_index_i = imdb.get_word_index()
        for w, idx in list(word_index_r.items())[:300]:
            if w.isalpha() and 3 <= len(w) <= 10:
                tokens.append(w.lower())
        for w, idx in list(word_index_i.items())[:300]:
            if w.isalpha() and 3 <= len(w) <= 10:
                tokens.append(w.lower())
    except Exception:
        tokens = [
            "report",
            "invoice",
            "clinic",
            "project",
            "family",
            "kitchen",
            "chapter",
            "budget",
            "fitness",
            "grocery",
        ]
    return tokens


def tokenize_text(text: str) -> List[str]:
    """Identical word + <word> character 3-gram tokenization used in Dart."""
    cleaned = re.sub(r"[^a-z0-9\s]", " ", text.lower())
    words = [w for w in cleaned.split() if w]
    tokens: List[str] = []
    for w in words:
        tokens.append(w)
        padded = f"<{w}>"
        if len(padded) >= 3:
            for i in range(len(padded) - 2):
                tokens.append(padded[i : i + 3])
    return tokens if tokens else ["<unk>"]


def apply_variations(phrase: str, rng: random.Random) -> str:
    words = phrase.split()
    # 1. Synonym swap
    if rng.random() < 0.45:
        for i, w in enumerate(words):
            if w in SYNONYMS and rng.random() < 0.6:
                words[i] = rng.choice(SYNONYMS[w])
    # 2. Mobile shorthand
    if rng.random() < 0.35:
        for i, w in enumerate(words):
            if w in SHORTHAND and rng.random() < 0.7:
                words[i] = SHORTHAND[w]
    out = " ".join(words)
    # 3. Keyboard transposition typo
    if rng.random() < 0.15 and len(out) > 5:
        idx = rng.randint(1, len(out) - 2)
        if out[idx].isalpha() and out[idx + 1].isalpha():
            chars = list(out)
            chars[idx], chars[idx + 1] = chars[idx + 1], chars[idx]
            out = "".join(chars)
    # 4. Case / punctuation jitter
    r = rng.random()
    if r < 0.2:
        out = out.capitalize() + "."
    elif r < 0.35:
        out = out.upper()
    return out


def generate_nlp_dataset(num_samples: int = 24000) -> Tuple[List[str], List[int], List[int], List[float]]:
    rng = random.Random(SEED)
    _ = load_keras_seed_tokens()
    texts: List[str] = []
    cats: List[int] = []
    prios: List[int] = []
    durs: List[float] = []

    base_durations = {
        "Work": [30, 45, 60, 90],
        "Personal": [15, 20, 30, 45],
        "Finance": [15, 20, 30],
        "Health": [15, 30, 45, 60],
        "Study": [45, 60, 90, 120],
        "Home": [15, 25, 30, 45],
    }

    for _ in range(num_samples):
        cat_idx = rng.randrange(len(CATEGORIES))
        cat_name = CATEGORIES[cat_idx]
        seed_phrase = rng.choice(DOMAIN_SEEDS[cat_name])
        varied = apply_variations(seed_phrase, rng)

        p_roll = rng.random()
        if p_roll < 0.30:
            prio_idx = 2  # High
            varied = f"{varied} {rng.choice(URGENCY_CUES)}"
        elif p_roll < 0.65:
            prio_idx = 1  # Medium
        else:
            prio_idx = 0  # Low
            if rng.random() < 0.5:
                varied = f"{varied} {rng.choice(LOW_CUES)}"

        dur = float(rng.choice(base_durations[cat_name]))
        if "meeting" in seed_phrase or "mtg" in varied or "standup" in varied:
            dur = 30.0
        elif "call" in seed_phrase or "pay" in seed_phrase:
            dur = 15.0

        texts.append(varied)
        cats.append(cat_idx)
        prios.append(prio_idx)
        durs.append(dur)

    return texts, cats, prios, durs


class TaskMultiTaskNet(nn.Module):
    def __init__(self, vocab_size: int, emb_dim: int = 32, hid_dim: int = 48) -> None:
        super().__init__()
        self.emb = nn.EmbeddingBag(vocab_size, emb_dim, mode="mean")
        self.norm = nn.LayerNorm(emb_dim)
        self.fc = nn.Linear(emb_dim, hid_dim)
        self.gelu = nn.GELU()
        self.drop = nn.Dropout(0.2)
        self.cat_head = nn.Linear(hid_dim, len(CATEGORIES))
        self.prio_head = nn.Linear(hid_dim, len(PRIORITIES))
        self.dur_head = nn.Linear(hid_dim, 1)

    def forward(self, indices: torch.Tensor, offsets: torch.Tensor):
        x = self.emb(indices, offsets)
        x = self.norm(x)
        x = self.gelu(self.fc(x))
        x = self.drop(x)
        return self.cat_head(x), self.prio_head(x), self.dur_head(x).squeeze(-1)


class TaskBehavioralNet(nn.Module):
    def __init__(self) -> None:
        super().__init__()
        self.fc1 = nn.Linear(10, 48)
        self.norm = nn.LayerNorm(48)
        self.gelu = nn.GELU()
        self.fc2 = nn.Linear(48, 32)
        self.defer_head = nn.Linear(32, 1)
        self.bucket_head = nn.Linear(32, len(BUCKETS))

    def forward(self, x: torch.Tensor):
        h = self.gelu(self.norm(self.fc1(x)))
        h = self.gelu(self.fc2(h))
        return self.defer_head(h).squeeze(-1), self.bucket_head(h)


class AdherenceDropOffNet(nn.Module):
    def __init__(self) -> None:
        super().__init__()
        self.fc1 = nn.Linear(9, 32)
        self.norm = nn.LayerNorm(32)
        self.gelu = nn.GELU()
        self.fc2 = nn.Linear(32, 16)
        self.miss_head = nn.Linear(16, 1)

    def forward(self, x: torch.Tensor):
        h = self.gelu(self.norm(self.fc1(x)))
        h = self.gelu(self.fc2(h))
        return self.miss_head(h).squeeze(-1)


def round_tensor(t: torch.Tensor, decimals: int = 3):
    return np.round(t.detach().cpu().numpy().astype(np.float64), decimals).tolist()


def train_multitask_nlp(out_dir: Path) -> None:
    print("Training TaskMultiTaskNet on 24,000 varied samples...")
    texts, cats, prios, durs = generate_nlp_dataset(24000)

    token_counts: Counter = Counter()
    raw_tokenized: List[List[str]] = []
    for txt in texts:
        toks = tokenize_text(txt)
        raw_tokenized.append(toks)
        token_counts.update(toks)

    # Prune vocabulary to top 2,200 tokens (plus <unk> at index 0)
    vocab: Dict[str, int] = {"<unk>": 0}
    for tok, _ in token_counts.most_common(2200):
        if tok not in vocab:
            vocab[tok] = len(vocab)

    tokenized: List[List[int]] = [
        [vocab.get(tok, 0) for tok in toks] for toks in raw_tokenized
    ]

    model = TaskMultiTaskNet(len(vocab), emb_dim=32, hid_dim=48)
    optimizer = torch.optim.AdamW(model.parameters(), lr=3e-3, weight_decay=1e-4)
    ce = nn.CrossEntropyLoss()
    mse = nn.SmoothL1Loss()

    batch_size = 256
    n = len(tokenized)
    indices_order = list(range(n))

    model.train()
    for epoch in range(8):
        random.shuffle(indices_order)
        total_loss = 0.0
        for start in range(0, n, batch_size):
            batch_ids = indices_order[start : start + batch_size]
            flat_tokens: List[int] = []
            offsets: List[int] = []
            for idx in batch_ids:
                offsets.append(len(flat_tokens))
                flat_tokens.extend(tokenized[idx])

            t_idx = torch.tensor(flat_tokens, dtype=torch.long)
            t_off = torch.tensor(offsets, dtype=torch.long)
            y_cat = torch.tensor([cats[i] for i in batch_ids], dtype=torch.long)
            y_prio = torch.tensor([prios[i] for i in batch_ids], dtype=torch.long)
            y_dur = torch.tensor([durs[i] / 60.0 for i in batch_ids], dtype=torch.float32)

            optimizer.zero_grad()
            p_cat, p_prio, p_dur = model(t_idx, t_off)
            loss = ce(p_cat, y_cat) + ce(p_prio, y_prio) + mse(p_dur, y_dur)
            loss.backward()
            optimizer.step()
            total_loss += float(loss.item())
        print(f"  Epoch {epoch + 1}/8 loss={total_loss / (n // batch_size):.4f}")

    model.eval()
    payload = {
        "vocab": vocab,
        "categories": CATEGORIES,
        "priorities": PRIORITIES,
        "weights": {
            "emb": round_tensor(model.emb.weight),
            "norm_weight": round_tensor(model.norm.weight),
            "norm_bias": round_tensor(model.norm.bias),
            "fc_weight": round_tensor(model.fc.weight),
            "fc_bias": round_tensor(model.fc.bias),
            "cat_weight": round_tensor(model.cat_head.weight),
            "cat_bias": round_tensor(model.cat_head.bias),
            "prio_weight": round_tensor(model.prio_head.weight),
            "prio_bias": round_tensor(model.prio_head.bias),
            "dur_weight": round_tensor(model.dur_head.weight),
            "dur_bias": round_tensor(model.dur_head.bias),
        },
    }
    (out_dir / "task_multitask_net.json").write_text(
        json.dumps(payload, separators=(",", ":"))
    )


def train_behavioral_net(out_dir: Path) -> None:
    print("Training TaskBehavioralNet on 16,000 chronotype samples...")
    rng = np.random.default_rng(SEED)
    n = 16000
    x_list = []
    y_defer = []
    y_bucket = []

    for i in range(n):
        chronotype = i % 4  # 0=Morning, 1=Afternoon, 2=Evening, 3=Night
        hour = rng.integers(0, 24)
        dow = rng.integers(0, 7)
        est_mins = rng.choice([15, 30, 45, 60, 90, 120])
        rollover = rng.integers(0, 6)
        subtasks = rng.integers(0, 8)
        is_high = int(rng.random() < 0.35)
        is_weekend = int(dow >= 5)
        has_time = int(rng.random() < 0.6)

        feats = [
            math.sin(2 * math.pi * hour / 24.0),
            math.cos(2 * math.pi * hour / 24.0),
            math.sin(2 * math.pi * dow / 7.0),
            math.cos(2 * math.pi * dow / 7.0),
            est_mins / 120.0,
            rollover / 5.0,
            subtasks / 10.0,
            float(is_high),
            float(is_weekend),
            float(has_time),
        ]
        x_list.append(feats)

        defer_score = 0.35 * (rollover / 5.0) + 0.25 * (est_mins / 120.0) + 0.15 * (1 - has_time) - 0.15 * is_high
        y_defer.append(1.0 if defer_score > 0.38 else 0.0)

        if is_high and chronotype == 0:
            bucket = 0
        elif est_mins >= 60 and chronotype in (0, 1):
            bucket = chronotype
        else:
            bucket = chronotype
        y_bucket.append(bucket)

    ds = TensorDataset(
        torch.tensor(x_list, dtype=torch.float32),
        torch.tensor(y_defer, dtype=torch.float32),
        torch.tensor(y_bucket, dtype=torch.long),
    )
    loader = DataLoader(ds, batch_size=256, shuffle=True)
    model = TaskBehavioralNet()
    opt = torch.optim.AdamW(model.parameters(), lr=3e-3)
    bce = nn.BCEWithLogitsLoss()
    ce = nn.CrossEntropyLoss()

    model.train()
    for _ in range(8):
        for bx, bd, bb in loader:
            opt.zero_grad()
            pd, pb = model(bx)
            loss = bce(pd, bd) + ce(pb, bb)
            loss.backward()
            opt.step()

    model.eval()
    payload = {
        "buckets": BUCKETS,
        "weights": {
            "fc1_weight": round_tensor(model.fc1.weight),
            "fc1_bias": round_tensor(model.fc1.bias),
            "norm_weight": round_tensor(model.norm.weight),
            "norm_bias": round_tensor(model.norm.bias),
            "fc2_weight": round_tensor(model.fc2.weight),
            "fc2_bias": round_tensor(model.fc2.bias),
            "defer_weight": round_tensor(model.defer_head.weight),
            "defer_bias": round_tensor(model.defer_head.bias),
            "bucket_weight": round_tensor(model.bucket_head.weight),
            "bucket_bias": round_tensor(model.bucket_head.bias),
        },
    }
    (out_dir / "task_behavioral_net.json").write_text(json.dumps(payload))


def train_dropoff_net(out_dir: Path) -> None:
    print("Training AdherenceDropOffNet on 16,000 adherence samples...")
    rng = np.random.default_rng(SEED + 1)
    n = 16000
    x_list = []
    y_miss = []

    for _ in range(n):
        hour = rng.integers(0, 24)
        dow = rng.integers(0, 7)
        is_weekend = int(dow >= 5)
        streak = rng.integers(0, 31)
        rolling_rate = float(rng.uniform(0.2, 1.0))
        median_offset = float(rng.uniform(-15, 90))
        is_high = int(rng.random() < 0.35)
        rollover = rng.integers(0, 6)

        feats = [
            math.sin(2 * math.pi * hour / 24.0),
            math.cos(2 * math.pi * hour / 24.0),
            math.sin(2 * math.pi * dow / 7.0),
            math.cos(2 * math.pi * dow / 7.0),
            float(is_weekend),
            streak / 30.0,
            rolling_rate,
            median_offset / 60.0,
            (rollover / 5.0) + (0.1 * is_high),
        ]
        x_list.append(feats)

        risk = (1.0 - rolling_rate) * 0.55 + (median_offset / 90.0) * 0.25 + (rollover / 5.0) * 0.20 + 0.1 * is_weekend - 0.15 * (streak / 30.0)
        y_miss.append(1.0 if risk > 0.42 else 0.0)

    ds = TensorDataset(
        torch.tensor(x_list, dtype=torch.float32),
        torch.tensor(y_miss, dtype=torch.float32),
    )
    loader = DataLoader(ds, batch_size=256, shuffle=True)
    model = AdherenceDropOffNet()
    opt = torch.optim.AdamW(model.parameters(), lr=3e-3)
    bce = nn.BCEWithLogitsLoss()

    model.train()
    for _ in range(8):
        for bx, ym in loader:
            opt.zero_grad()
            pm = model(bx)
            loss = bce(pm, ym)
            loss.backward()
            opt.step()

    model.eval()
    payload = {
        "weights": {
            "fc1_weight": round_tensor(model.fc1.weight),
            "fc1_bias": round_tensor(model.fc1.bias),
            "norm_weight": round_tensor(model.norm.weight),
            "norm_bias": round_tensor(model.norm.bias),
            "fc2_weight": round_tensor(model.fc2.weight),
            "fc2_bias": round_tensor(model.fc2.bias),
            "miss_weight": round_tensor(model.miss_head.weight),
            "miss_bias": round_tensor(model.miss_head.bias),
        }
    }
    (out_dir / "adherence_dropoff_net.json").write_text(json.dumps(payload))


def main() -> None:
    root = Path(__file__).resolve().parent.parent
    out_dir = root / "assets" / "ml"
    out_dir.mkdir(parents=True, exist_ok=True)

    train_multitask_nlp(out_dir)
    train_behavioral_net(out_dir)
    train_dropoff_net(out_dir)
    print(f"Exported all 3 PyTorch model weight files to {out_dir}")


if __name__ == "__main__":
    main()
