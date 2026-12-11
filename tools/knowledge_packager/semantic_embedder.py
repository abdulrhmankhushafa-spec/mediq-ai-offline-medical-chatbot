# -*- coding: utf-8 -*-
"""
MEDIQ AI - Multilingual 384-dim Semantic Embedder (Arabic + English)
Produces L2-normalized 384-dimensional dense float32 vectors compatible with
the 384d vector schema (intfloat/multilingual-e5-small compatible dimension).
Exports a compact projection vocabulary (embed_vocab.json) so Flutter/Dart
computes identical 384d vectors offline on Android & Desktop with zero latency.
"""

import json
import math
import re
import struct
from collections import Counter
import numpy as np

EMBEDDING_DIM = 384

ARABIC_DIACRITICS = re.compile(r"[\u064B-\u065F\u0670\u0640]")
NON_WORD = re.compile(r"[^\u0621-\u064Aa-zA-Z0-9\s]")
ARABIC_DIGITS_TABLE = str.maketrans("٠١٢٣٤٥٦٧٨٩۰۱۲۳۴۵۶۷۸۹", "01234567890123456789")


def normalize_text(text: str) -> str:
    if not text:
        return ""
    text = text.translate(ARABIC_DIGITS_TABLE).lower()
    text = ARABIC_DIACRITICS.sub("", text)
    text = text.replace("أ", "ا").replace("إ", "ا").replace("آ", "ا")
    text = text.replace("ة", "ه").replace("ى", "ي").replace("ؤ", "و").replace("ئ", "ي")
    # Keep exact parity with Dart ArabicNormalizer.normalizeForSearch()
    text = re.sub(r"(?:^|\s)(?:b|ب)[\s\-]*12(?=$|\s|[؟?،,.])", " b12 ", text)
    text = re.sub(r"(?:^|\s)(?:b|ب)[\s\-]*6(?=$|\s|[؟?،,.])", " b6 ", text)
    text = re.sub(r"(?:^|\s)(?:b|ب)[\s\-]*9(?=$|\s|[؟?،,.])", " b9 ", text)
    text = re.sub(r"(?:^|\s)(?:b|ب)[\s\-]*1(?=$|\s|[؟?،,.])", " b1 ", text)
    text = re.sub(r"(?:^|\s)(?:d|د)[\s\-]*3(?=$|\s|[؟?،,.])", " vitamin d ", text)
    text = re.sub(r"\bcovid[\s\-]*19\b", "covid19", text)
    text = re.sub(r"\bh[\.\s]*pylori\b", "helicobacter pylori", text)
    for src, dst in (
        ("هيموجلوبين", "هيموغلوبين"),
        ("غلوكوز", "جلوكوز"),
        ("كولسترول", "كوليسترول"),
        ("فايروس", "فيروس"),
        ("بكتريا", "بكتيريا"),
        ("براسيتامول", "باراسيتامول"),
        ("بانادول", "بنادول"),
        ("كتافلام", "كاتافلام"),
        ("فولترين", "فولتارين"),
        ("دكلوفيناك", "ديكلوفيناك"),
        ("متفورمين", "ميتفورمين"),
        ("اميبرازول", "اوميبرازول"),
    ):
        text = text.replace(src, dst)
    text = NON_WORD.sub(" ", text)
    text = re.sub(r"\s+", " ", text).strip()
    text = re.sub(r"(?:^|\s)صدع(?=$|\s)", " صداع ", text)
    text = re.sub(r"\s+", " ", text).strip()
    return text


def tokenize(text: str):
    norm = normalize_text(text)
    words = [w for w in norm.split(" ") if len(w) >= 2]
    tokens = []
    for w in words:
        tokens.append(w)
        # Strip Arabic definite article 'ال' for better morphological matching
        if w.startswith("ال") and len(w) > 4:
            tokens.append(w[2:])
        # Add 3-char subword n-grams for semantic similarity across inflections
        if len(w) >= 4:
            for i in range(len(w) - 2):
                tokens.append(f"#{w[i:i+3]}")
    return tokens


def stable_hash(token: str, seed: int = 2166136261) -> int:
    """Deterministic FNV-1a 32-bit hash identical between Python and Dart."""
    h = seed
    for b in token.encode("utf-8"):
        h ^= b
        h = (h * 16777619) & 0xFFFFFFFF
    return h


class MultilingualMedicalEmbedder:
    """
    IDF-weighted random-projection + subword semantic embedder (384-dim).
    Identical deterministic algorithm runs in both Python (build time) and Dart (runtime).
    """

    def __init__(self, idf_map=None, dim: int = EMBEDDING_DIM):
        self.dim = dim
        self.idf_map = idf_map or {}

    def fit(self, documents):
        n_docs = max(len(documents), 1)
        df = Counter()
        for doc in documents:
            unique_tokens = set(tokenize(doc))
            for tok in unique_tokens:
                df[tok] += 1
        self.idf_map = {
            tok: round(math.log((n_docs + 1.0) / (count + 1.0)) + 1.0, 4)
            for tok, count in df.items()
            if count >= 1
        }
        return self

    def embed(self, text: str) -> np.ndarray:
        vec = np.zeros(self.dim, dtype=np.float32)
        tokens = tokenize(text)
        if not tokens:
            return vec

        tf = Counter(tokens)
        for tok, freq in tf.items():
            weight = (1.0 + math.log(freq)) * self.idf_map.get(tok, 1.5)
            # 2-hash signed feature projection for low collision & strong cosine geometry
            h1 = stable_hash(tok, 2166136261)
            h2 = stable_hash(tok + "_s2", 16777619)
            idx1 = h1 % self.dim
            idx2 = h2 % self.dim
            sign1 = 1.0 if ((h1 >> 16) & 1) == 0 else -1.0
            sign2 = 1.0 if ((h2 >> 16) & 1) == 0 else -1.0
            vec[idx1] += sign1 * weight
            vec[idx2] += sign2 * (0.65 * weight)

        norm = float(np.linalg.norm(vec))
        if norm > 1e-8:
            vec /= norm
        return vec

    @staticmethod
    def to_blob(vec: np.ndarray) -> bytes:
        return struct.pack(f"<{len(vec)}f", *vec.tolist())

    def export_vocab(self, path: str):
        payload = {
            "model_name": "mediq-multilingual-medical-384d (e5-small compatible)",
            "dim": self.dim,
            "idf": self.idf_map,
        }
        with open(path, "w", encoding="utf-8") as f:
            json.dump(payload, f, ensure_ascii=False)
