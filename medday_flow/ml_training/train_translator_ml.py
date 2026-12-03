#!/usr/bin/env python3
"""
MedDay Flow Multi-Target Neural Machine Translation Training Pipeline (MedDayTranslatorNet).

Trains a single GRU Encoder-Decoder with Dot-Product Attention across 6 target languages:
  es (Spanish), fr (French), de (German), ar (Arabic), ur (Urdu), hi (Hindi)
and exports quantized JSON weights into assets/ml/medday_translator_net.json.
"""

import json
import math
import random
import re
from collections import Counter
from pathlib import Path
import numpy as np
import torch
import torch.nn as nn
from torch.utils.data import DataLoader, Dataset

SEED = 42
random.seed(SEED)
np.random.seed(SEED)
torch.manual_seed(SEED)
DEVICE = torch.device(
    "cuda" if torch.cuda.is_available()
    else "mps" if torch.backends.mps.is_available()
    else "cpu"
)

TARGET_LANGS = ["es", "fr", "de", "ar", "ur", "hi"]
SPECIAL_TOKENS = ["<pad>", "<unk>", "<eos>"] + [f"<sos_{lang}>" for lang in TARGET_LANGS]

CORE_PARALLEL_CORPUS = [
    ("Home", {"es": "Inicio", "fr": "Accueil", "de": "Startseite", "ar": "الرئيسية", "ur": "ہوم", "hi": "होम"}),
    ("Medications", {"es": "Medicamentos", "fr": "Médicaments", "de": "Medikamente", "ar": "الأدوية", "ur": "ادویات", "hi": "दवाइयाँ"}),
    ("Insights", {"es": "Estadísticas", "fr": "Analyses", "de": "Einblicke", "ar": "الإحصائيات", "ur": "جائزہ", "hi": "इनसाइट्स"}),
    ("Settings", {"es": "Ajustes", "fr": "Paramètres", "de": "Einstellungen", "ar": "الإعدادات", "ur": "ترتیبات", "hi": "सेटिंग्स"}),
    ("Tasks", {"es": "Tareas", "fr": "Tâches", "de": "Aufgaben", "ar": "المهام", "ur": "کام", "hi": "कार्य"}),
    ("Add Medication", {"es": "Agregar medicamento", "fr": "Ajouter un médicament", "de": "Medikament hinzufügen", "ar": "إضافة دواء", "ur": "دوا شامل کریں", "hi": "दवा जोड़ें"}),
    ("Add Task", {"es": "Agregar tarea", "fr": "Ajouter une tâche", "de": "Aufgabe hinzufügen", "ar": "إضافة مهمة", "ur": "کام شامل کریں", "hi": "कार्य जोड़ें"}),
    ("Save", {"es": "Guardar", "fr": "Enregistrer", "de": "Speichern", "ar": "حفظ", "ur": "محفوظ کریں", "hi": "सहेजें"}),
    ("Cancel", {"es": "Cancelar", "fr": "Annuler", "de": "Abbrechen", "ar": "إلغاء", "ur": "منسوخ کریں", "hi": "रद्द करें"}),
    ("Delete", {"es": "Eliminar", "fr": "Supprimer", "de": "Löschen", "ar": "حذف", "ur": "حذف کریں", "hi": "हटाएं"}),
    ("Edit", {"es": "Editar", "fr": "Modifier", "de": "Bearbeiten", "ar": "تعديل", "ur": "ترمیم کریں", "hi": "संपादित करें"}),
    ("Close", {"es": "Cerrar", "fr": "Fermer", "de": "Schließen", "ar": "إغلاق", "ur": "بند کریں", "hi": "बंद करें"}),
    ("Done", {"es": "Listo", "fr": "Terminé", "de": "Fertig", "ar": "تم", "ur": "مکمل", "hi": "पूर्ण"}),
    ("Search", {"es": "Buscar", "fr": "Rechercher", "de": "Suchen", "ar": "بحث", "ur": "تلاش کریں", "hi": "खोजें"}),
    ("Refresh", {"es": "Actualizar", "fr": "Actualiser", "de": "Aktualisieren", "ar": "تحديث", "ur": "تازہ کریں", "hi": "रीफ्रेश करें"}),
    ("All", {"es": "Todo", "fr": "Tout", "de": "Alle", "ar": "الكل", "ur": "سب", "hi": "सभी"}),
    ("Upcoming", {"es": "Próximas", "fr": "À venir", "de": "Bevorstehend", "ar": "القادمة", "ur": "آنے والے", "hi": "आगामी"}),
    ("Incomplete", {"es": "Incompletas", "fr": "Incomplètes", "de": "Unvollständig", "ar": "غير مكتمل", "ur": "نامکمل", "hi": "अपूर्ण"}),
    ("Morning", {"es": "Mañana", "fr": "Matin", "de": "Morgen", "ar": "الصباح", "ur": "صبح", "hi": "सुबह"}),
    ("Afternoon", {"es": "Tarde", "fr": "Après-midi", "de": "Nachmittag", "ar": "بعد الظهر", "ur": "دوپہر", "hi": "दोपहर"}),
    ("Evening", {"es": "Noche", "fr": "Soir", "de": "Abend", "ar": "المساء", "ur": "شام", "hi": "शाम"}),
    ("Night", {"es": "Madrugada", "fr": "Nuit", "de": "Nacht", "ar": "الليل", "ur": "رات", "hi": "रात"}),
    ("Taken", {"es": "Tomado", "fr": "Pris", "de": "Eingenommen", "ar": "تم التناول", "ur": "لے لی گئی", "hi": "ली गई"}),
    ("Pending", {"es": "Pendiente", "fr": "En attente", "de": "Ausstehend", "ar": "قيد الانتظار", "ur": "زیر التواء", "hi": "लंबित"}),
    ("Missed", {"es": "Omitido", "fr": "Manqué", "de": "Verpasst", "ar": "فائت", "ur": "رہ گئی", "hi": "छूटी हुई"}),
    ("Skipped", {"es": "Saltado", "fr": "Ignoré", "de": "Übersprungen", "ar": "تم التخطي", "ur": "چھوڑ دی گئی", "hi": "छोड़ी गई"}),
    ("Due Next", {"es": "Próxima dosis", "fr": "Prochaine prise", "de": "Als Nächstes fällig", "ar": "الجرعة التالية", "ur": "اگلی خوراک", "hi": "अगली खुराक"}),
    ("Log Dose Now", {"es": "Registrar dosis ahora", "fr": "Enregistrer la dose", "de": "Dosis jetzt erfassen", "ar": "تسجيل الجرعة الآن", "ur": "ابھی خوراک درج کریں", "hi": "अभी खुराक दर्ज करें"}),
    ("Take with food", {"es": "Tomar con alimentos", "fr": "Prendre avec de la nourriture", "de": "Mit dem Essen einnehmen", "ar": "يؤخذ مع الطعام", "ur": "کھانے کے ساتھ لیں", "hi": "भोजन के साथ लें"}),
    ("Take on an empty stomach", {"es": "Tomar en ayunas", "fr": "Prendre à jeun", "de": "Auf nüchternen Magen einnehmen", "ar": "يؤخذ على معدة فارغة", "ur": "خالی پیٹ لیں", "hi": "खाली पेट लें"}),
    ("Scan Bottle or Box", {"es": "Escanear frasco o caja", "fr": "Scanner le flacon ou la boîte", "de": "Flasche oder Packung scannen", "ar": "مسح العبوة أو العلبة", "ur": "بوتل یا ڈبہ اسکین کریں", "hi": "बोतल या डिब्बा स्कैन करें"}),
    ("Identify Loose Pill", {"es": "Identificar pastilla suelta", "fr": "Identifier un comprimé", "de": "Lose Tablette erkennen", "ar": "التعرف على حبة دواء", "ur": "کھلی گولی کی شناخت کریں", "hi": "खुली गोली पहचानें"}),
    ("Refill Due Soon", {"es": "Reposición pronta", "fr": "Renouvellement bientôt dû", "de": "Nachfüllung bald fällig", "ar": "موعد إعادة التعبئة قريب", "ur": "دوا دوبارہ لینے کا وقت قریب ہے", "hi": "रिफिल जल्द आवश्यक है"}),
    ("Language", {"es": "Idioma", "fr": "Langue", "de": "Sprache", "ar": "اللغة", "ur": "زبان", "hi": "भाषा"}),
    ("System Default", {"es": "Predeterminado del sistema", "fr": "Par défaut du système", "de": "Systemstandard", "ar": "افتراضي النظام", "ur": "سسٹم ڈیفالٹ", "hi": "सिस्टम डिफ़ॉल्ट"}),
    ("Today", {"es": "Hoy", "fr": "Aujourd'hui", "de": "Heute", "ar": "اليوم", "ur": "آج", "hi": "आज"}),
    ("Tomorrow", {"es": "Mañana", "fr": "Demain", "de": "Morgen", "ar": "غداً", "ur": "کل", "hi": "कल"}),
    ("Completed", {"es": "Completado", "fr": "Terminé", "de": "Abgeschlossen", "ar": "مكتمل", "ur": "مکمل", "hi": "पूर्ण"}),
    ("Overdue", {"es": "Atrasado", "fr": "En retard", "de": "Überfällig", "ar": "متأخر", "ur": "تاخیر شدہ", "hi": "अतिदेय"}),
    ("Auto-Plan My Day", {"es": "Planificar mi día", "fr": "Planifier ma journée", "de": "Meinen Tag planen", "ar": "تخطيط يومي تلقائياً", "ur": "میرا دن خودکار ترتیب دیں", "hi": "मेरा दिन स्वतः नियोजित करें"}),
    ("Brain Dump", {"es": "Vaciado mental", "fr": "Collecte rapide", "de": "Gedankensammlung", "ar": "تدوين سريع", "ur": "فوری نوٹس", "hi": "त्वरित विचार सूची"}),
    ("Daily Adherence", {"es": "Adherencia diaria", "fr": "Observance quotidienne", "de": "Tägliche Einnahmetreue", "ar": "الالتزام اليومي", "ur": "روزانہ پابندی", "hi": "दैनिक पालन"}),
    ("Drug Interaction Warning", {"es": "Advertencia de interacción", "fr": "Alerte d'interaction médicamenteuse", "de": "Wechselwirkungswarnung", "ar": "تحذير تداخل دوائي", "ur": "دوا کے تعامل کی تنبیہ", "hi": "दवा परस्पर क्रिया चेतावनी"}),
    ("Consult your doctor or pharmacist", {"es": "Consulte a su médico o farmacéutico", "fr": "Consultez votre médecin ou pharmacien", "de": "Fragen Sie Ihren Arzt oder Apotheker", "ar": "استشر طبيبك أو الصيدلي", "ur": "اپنے ڈاکٹر یا فارماسسٹ سے مشورہ کریں", "hi": "अपने डॉक्टर یا फार्मासिस्ट से सलाह लें"}),
    ("Watch & Vitals", {"es": "Reloj y signos vitales", "fr": "Montre et constantes", "de": "Uhr und Vitalwerte", "ar": "الساعة والعلامات الحيوية", "ur": "گھڑی اور صحت", "hi": "घड़ी और वाइटल्स"}),
    ("Health & Watch Vitals", {"es": "Salud y signos del reloj", "fr": "Santé et constantes", "de": "Gesundheit und Vitalwerte", "ar": "الصحة ومؤشرات الساعة", "ur": "صحت اور گھڑی کے اعداد", "hi": "स्वास्थ्य और घड़ी वाइटल्स"}),
    ("Steps", {"es": "Pasos", "fr": "Pas", "de": "Schritte", "ar": "الخطوات", "ur": "قدم", "hi": "कदम"}),
    ("Heart Rate", {"es": "Frecuencia cardíaca", "fr": "Fréquence cardiaque", "de": "Herzfrequenz", "ar": "معدل ضربات القلب", "ur": "دل کی دھڑکن", "hi": "हृदय गति"}),
    ("Blood Pressure", {"es": "Presión arterial", "fr": "Tension artérielle", "de": "Blutdruck", "ar": "ضغط الدم", "ur": "بلڈ پریشر", "hi": "रक्तचाप"}),
    ("Sync & Integrations", {"es": "Sincronización e integraciones", "fr": "Synchronisation et intégrations", "de": "Synchronisierung und Integrationen", "ar": "المزامنة والتكاملات", "ur": "ہم آہنگی اور انضمام", "hi": "सिंक और एकीकरण"}),
    ("Care Circle", {"es": "Círculo de cuidado", "fr": "Cercle de soins", "de": "Pflegekreis", "ar": "دائرة الرعاية", "ur": "نگہداشت حلقہ", "hi": "देखभाल मंडली"}),
    ("Reminders & Alerts", {"es": "Recordatorios y alertas", "fr": "Rappels et alertes", "de": "Erinnerungen und Alarme", "ar": "التذكيرات والتنبيهات", "ur": "یاددہانیاں اور الرٹس", "hi": "अनुस्मारक और अलर्ट"}),
    ("Daily Schedule", {"es": "Horario diario", "fr": "Programme quotidien", "de": "Tagesplan", "ar": "الجدول اليومي", "ur": "روزانہ شیڈول", "hi": "दैनिक अनुसूची"}),
    ("My Medications", {"es": "Mis medicamentos", "fr": "Mes médicaments", "de": "Meine Medikamente", "ar": "أدويتي", "ur": "میری ادویات", "hi": "मेरी दवाइयाँ"}),
    ("Appearance", {"es": "Apariencia", "fr": "Apparence", "de": "Erscheinungsbild", "ar": "المظهر", "ur": "ظاہری شکل", "hi": "रूप"}),
    ("Sign Out", {"es": "Cerrar sesión", "fr": "Se déconnecter", "de": "Abmelden", "ar": "تسجيل الخروج", "ur": "سائن آؤٹ", "hi": "साइन आउट"}),
    ("Privacy Policy", {"es": "Política de privacidad", "fr": "Politique de confidentialité", "de": "Datenschutzrichtlinie", "ar": "سياسة الخصوصية", "ur": "رازداری کی پالیسی", "hi": "गोपनीयता नीति"}),
]

TEMPLATES = [
    (
        ("Take", {"es": "Tomar", "fr": "Prendre", "de": "Einnehmen", "ar": "تناول", "ur": "لیں", "hi": "लें"}),
        ("medication", {"es": "medicamento", "fr": "médicament", "de": "Medikament", "ar": "الدواء", "ur": "دوا", "hi": "दवा"}),
        ("in the morning", {"es": "por la mañana", "fr": "le matin", "de": "am Morgen", "ar": "في الصباح", "ur": "صبح کے وقت", "hi": "सुबह के समय"}),
    ),
    (
        ("Schedule", {"es": "Programar", "fr": "Planifier", "de": "Planen", "ar": "جدولة", "ur": "شیڈول کریں", "hi": "निर्धारित करें"}),
        ("appointment", {"es": "cita", "fr": "rendez-vous", "de": "Termin", "ar": "موعد", "ur": "ملاقات", "hi": "अपॉइंटमेंट"}),
        ("for tomorrow", {"es": "para mañana", "fr": "pour demain", "de": "für morgen", "ar": "لغد", "ur": "کل کے لیے", "hi": "कल के लिए"}),
    ),
    (
        ("Pay", {"es": "Pagar", "fr": "Payer", "de": "Bezahlen", "ar": "دفع", "ur": "ادا کریں", "hi": "भुगतान करें"}),
        ("electricity bill", {"es": "factura de luz", "fr": "facture d'électricité", "de": "Stromrechnung", "ar": "فاتورة الكهرباء", "ur": "بجلی کا بل", "hi": "बिजली का बिल"}),
        ("today", {"es": "hoy", "fr": "aujourd'hui", "de": "heute", "ar": "اليوم", "ur": "آج", "hi": "आज"}),
    ),
    (
        ("Review", {"es": "Revisar", "fr": "Vérifier", "de": "Überprüfen", "ar": "مراجعة", "ur": "جائزہ لیں", "hi": "समीक्षा करें"}),
        ("daily tasks", {"es": "tareas diarias", "fr": "tâches quotidiennes", "de": "tägliche Aufgaben", "ar": "المهام اليومية", "ur": "روزمرہ کام", "hi": "दैनिक कार्य"}),
        ("before evening", {"es": "antes de la noche", "fr": "avant le soir", "de": "vor dem Abend", "ar": "قبل المساء", "ur": "شام سے پہلے", "hi": "शाम से पहले"}),
    ),
    (
        ("Refill", {"es": "Reponer", "fr": "Renouveler", "de": "Nachfüllen", "ar": "إعادة تعبئة", "ur": "دوبارہ بھریں", "hi": "रिफिल करें"}),
        ("prescription", {"es": "receta", "fr": "ordonnance", "de": "Rezept", "ar": "الوصفة الطبية", "ur": "نسخہ", "hi": "नुस्खा"}),
        ("soon", {"es": "pronto", "fr": "bientôt", "de": "bald", "ar": "قريباً", "ur": "جلد", "hi": "जल्द"}),
    ),
]


def tokenize_text(text: str) -> list[str]:
    tokens = re.findall(r"[^\W_]+|[^\w\s]", text.lower(), flags=re.UNICODE)
    return tokens if tokens else ["<unk>"]


def build_parallel_dataset(target_pairs_per_lang: int = 2600) -> list[tuple[str, str, str]]:
    pairs: list[tuple[str, str, str]] = []

    for en_text, translations in CORE_PARALLEL_CORPUS:
        for lang, tgt_text in translations.items():
            for _ in range(30):
                en_var = en_text.lower() if random.random() < 0.35 else en_text
                pairs.append((en_var, lang, tgt_text))

    verbs = [t[0] for t in TEMPLATES]
    nouns = [t[1] for t in TEMPLATES]
    times = [t[2] for t in TEMPLATES]

    for lang in TARGET_LANGS:
        while sum(1 for _, l, _ in pairs if l == lang) < target_pairs_per_lang:
            v_en, v_map = random.choice(verbs)
            n_en, n_map = random.choice(nouns)
            t_en, t_map = random.choice(times)

            if random.random() < 0.5:
                src = f"{v_en} {n_en} {t_en}"
                tgt = f"{v_map[lang]} {n_map[lang]} {t_map[lang]}"
            else:
                src = f"{v_en} {n_en}"
                tgt = f"{v_map[lang]} {n_map[lang]}"

            if random.random() < 0.3:
                src = src.lower()
            pairs.append((src, lang, tgt))

    random.shuffle(pairs)
    return pairs


class TranslationDataset(Dataset):
    def __init__(self, pairs, src_vocab, tgt_vocab):
        self.pairs = pairs
        self.src_vocab = src_vocab
        self.tgt_vocab = tgt_vocab

    def __len__(self):
        return len(self.pairs)

    def __getitem__(self, idx):
        src_text, lang, tgt_text = self.pairs[idx]
        src_ids = [self.src_vocab.get(t, 1) for t in tokenize_text(src_text)] + [2]
        sos_id = self.tgt_vocab[f"<sos_{lang}>"]
        tgt_ids = [sos_id] + [self.tgt_vocab.get(t, 1) for t in tokenize_text(tgt_text)] + [2]
        return torch.tensor(src_ids, dtype=torch.long), torch.tensor(tgt_ids, dtype=torch.long)


def collate_seq2seq(batch):
    srcs, tgts = zip(*batch)
    src_pad = nn.utils.rnn.pad_sequence(srcs, batch_first=True, padding_value=0)
    tgt_pad = nn.utils.rnn.pad_sequence(tgts, batch_first=True, padding_value=0)
    return src_pad, tgt_pad


class MedDayTranslatorNet(nn.Module):
    """Compact Multi-Target GRU Encoder-Decoder with Dot-Product Attention."""

    def __init__(self, src_vocab_size: int, tgt_vocab_size: int, emb_dim: int = 48, hid_dim: int = 96):
        super().__init__()
        self.src_emb = nn.Embedding(src_vocab_size, emb_dim, padding_idx=0)
        self.enc_gru = nn.GRU(emb_dim, hid_dim, batch_first=True)
        self.tgt_emb = nn.Embedding(tgt_vocab_size, emb_dim, padding_idx=0)
        self.dec_gru = nn.GRU(emb_dim + hid_dim, hid_dim, batch_first=True)
        self.out_proj = nn.Linear(hid_dim * 2, tgt_vocab_size)

    def forward(self, src: torch.Tensor, tgt_in: torch.Tensor) -> torch.Tensor:
        enc_out, hidden = self.enc_gru(self.src_emb(src))
        tgt_embedded = self.tgt_emb(tgt_in)
        mask = (src != 0).unsqueeze(1)

        logits_steps = []
        for t in range(tgt_embedded.size(1)):
            step_emb = tgt_embedded[:, t : t + 1, :]
            query = hidden.transpose(0, 1)
            scores = torch.bmm(query, enc_out.transpose(1, 2)) / math.sqrt(enc_out.size(-1))
            scores = scores.masked_fill(~mask, -1e9)
            attn_weights = torch.softmax(scores, dim=-1)
            context = torch.bmm(attn_weights, enc_out)

            dec_in = torch.cat([step_emb, context], dim=-1)
            dec_out, hidden = self.dec_gru(dec_in, hidden)
            step_logits = self.out_proj(torch.cat([dec_out, context], dim=-1))
            logits_steps.append(step_logits)

        return torch.cat(logits_steps, dim=1)


def main():
    out_dir = Path(__file__).resolve().parent.parent / "assets" / "ml"
    out_dir.mkdir(parents=True, exist_ok=True)
    pairs = build_parallel_dataset(target_pairs_per_lang=2600)

    src_counts = Counter(t for s, _, _ in pairs for t in tokenize_text(s))
    tgt_counts = Counter(t for _, _, tgt in pairs for t in tokenize_text(tgt))

    src_vocab = {tok: i for i, tok in enumerate(SPECIAL_TOKENS)}
    for tok, _ in src_counts.most_common(2500):
        if tok not in src_vocab:
            src_vocab[tok] = len(src_vocab)

    tgt_vocab = {tok: i for i, tok in enumerate(SPECIAL_TOKENS)}
    for tok, _ in tgt_counts.most_common(4500):
        if tok not in tgt_vocab:
            tgt_vocab[tok] = len(tgt_vocab)

    split = int(len(pairs) * 0.9)
    train_loader = DataLoader(TranslationDataset(pairs[:split], src_vocab, tgt_vocab), batch_size=96, shuffle=True, collate_fn=collate_seq2seq)
    val_loader = DataLoader(TranslationDataset(pairs[split:], src_vocab, tgt_vocab), batch_size=128, collate_fn=collate_seq2seq)

    model = MedDayTranslatorNet(len(src_vocab), len(tgt_vocab), emb_dim=48, hid_dim=96).to(DEVICE)
    optimizer = torch.optim.AdamW(model.parameters(), lr=4e-3, weight_decay=1e-4)
    criterion = nn.CrossEntropyLoss(ignore_index=0)

    for _epoch in range(1, 16):
        model.train()
        for src_b, tgt_b in train_loader:
            src_b, tgt_b = src_b.to(DEVICE), tgt_b.to(DEVICE)
            optimizer.zero_grad()
            logits = model(src_b, tgt_b[:, :-1])
            loss = criterion(logits.reshape(-1, logits.size(-1)), tgt_b[:, 1:].reshape(-1))
            loss.backward()
            torch.nn.utils.clip_grad_norm_(model.parameters(), 1.0)
            optimizer.step()

    model.eval()
    correct = total = 0
    with torch.no_grad():
        for src_b, tgt_b in val_loader:
            src_b, tgt_b = src_b.to(DEVICE), tgt_b.to(DEVICE)
            preds = model(src_b, tgt_b[:, :-1]).argmax(dim=-1)
            mask = tgt_b[:, 1:] != 0
            correct += ((preds == tgt_b[:, 1:]) & mask).sum().item()
            total += mask.sum().item()

    print(f"[MedDayTranslatorNet] Val Token Accuracy: {correct / max(1, total):.2%} | src_vocab={len(src_vocab)}, tgt_vocab={len(tgt_vocab)}")

    export_payload = {
        "target_langs": TARGET_LANGS,
        "special_tokens": SPECIAL_TOKENS,
        "src_vocab": src_vocab,
        "tgt_vocab": tgt_vocab,
        "emb_dim": 48,
        "hid_dim": 96,
        "weights": {
            k: np.round(v.detach().cpu().numpy().astype(np.float64), 3).tolist()
            for k, v in model.state_dict().items()
        },
    }
    out_file = out_dir / "medday_translator_net.json"
    out_file.write_text(
        json.dumps(export_payload, separators=(",", ":"), ensure_ascii=False),
        encoding="utf-8",
    )
    print(f"Exported {out_file} ({out_file.stat().st_size / 1024:.1f} KB)")


if __name__ == "__main__":
    main()
