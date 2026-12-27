"""Enough of wcwidth for these screens: every character is one wide."""
import unicodedata
def wcwidth(c):
    return 0 if unicodedata.combining(c) else 1
