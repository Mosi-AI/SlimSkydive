"""Create Word notes and edit an explicitly selected document. Never overwrite the source."""
from dataclasses import dataclass
from datetime import datetime
import io
from pathlib import Path
import re
import secrets


@dataclass(frozen=True)
class Edit:
    old: str
    new: str


def edit_request(text):
    text = text.strip(" 。.!！")
    match = re.fullmatch(r"(?:please )?(?:replace|change) (.{1,80}?) (?:with|to) (.{1,160}?)"
                         r"(?: in (?:the |my )?(?:word )?document)?", text, re.I)
    if not match:
        match = re.fullmatch(r"(?:请)?(?:帮我)?(?:将|把)(?:文档[中里]的?)?(.{1,80}?)(?:改为|替换为|改成|换成)(.{1,160})", text)
    if match:
        old, new = (v.strip(" ,，“”‘’\"'") for v in match.groups())
        if old and new and old != new:
            return Edit(old, new)


def contribution_runs(text):
    """Accept only a paragraph with explicit, inline innovation spans."""
    if not isinstance(text, str):
        raise ValueError("analysis_failed")
    parts = re.split(r"\*\*(.+?)\*\*", text.strip())
    if (len(parts) not in (3, 5) or any("*" in s for s in parts)
            or not text.isprintable() or len(text) > 1600
            or len(re.findall("[一-鿿]", "".join(parts[::2]))) < 10
            or any(not 2 <= len(s.strip()) <= 100 for s in parts[1::2])):
        raise ValueError("analysis_failed")
    return [(s, bool(i % 2)) for i, s in enumerate(parts) if s]


def create(title, url, abstract, summary="", source=None, *, contribution=None):
    from docx import Document
    from docx.shared import Inches, Pt, RGBColor
    from docx.oxml.ns import qn
    from docx.oxml import OxmlElement
    from docx.opc.constants import RELATIONSHIP_TYPE as RT
    document = Document(source)
    if not source:
        section = document.sections[0]
        section.page_width = Inches(8.5)
        section.page_height = Inches(11)
        section.left_margin = section.right_margin = Inches(1)
        section.top_margin = section.bottom_margin = Inches(1)
        for style, size in (("Normal", 12), ("Title", 18), ("Heading 1", 15)):
            st = document.styles[style]
            st.font.name = "Times New Roman"
            st.font.size = Pt(size)
            st.font.color.rgb = RGBColor(0, 0, 0)
            st.font.bold = style != "Normal"
            fonts = st._element.rPr.rFonts
            for key in list(fonts.attrib):
                if "theme" in key.lower():
                    del fonts.attrib[key]
            fonts.set(qn("w:eastAsia"), "SimSun")
            fmt = st.paragraph_format
            fmt.space_before, fmt.space_after = Pt(12 if style == "Heading 1" else 0), Pt(6)
            fmt.line_spacing = 1.1
            if style != "Normal":
                fmt.keep_with_next = True
                border = st._element.pPr.find(qn("w:pBdr"))
                if border is not None:
                    st._element.pPr.remove(border)
        document.core_properties.title = title
    document.add_heading(title, level=1 if source else 0)
    p = document.add_paragraph()
    p.paragraph_format.keep_with_next = True
    link = OxmlElement("w:hyperlink")
    link.set(qn("r:id"), p.part.relate_to(url, RT.HYPERLINK, is_external=True))
    run = p.add_run("ACL Anthology" if "aclanthology.org/" in url else "OpenReview")
    run.font.color.rgb = RGBColor(30, 75, 127)
    run.font.underline = True
    link.append(run._r)
    p._p.append(link)
    if summary:
        document.add_heading("研究概述" if re.search("[一-鿿]", summary) else "Summary", level=1)
        document.add_paragraph(summary)
    document.add_heading("Abstract", level=1)
    body = document.add_paragraph(abstract)
    if contribution is not None:
        runs = contribution_runs(contribution)
        body.runs[0].bold = False
        document.add_heading("研究贡献分析", level=1)
        paragraph = document.add_paragraph()
        for value, bold in runs:
            run = paragraph.add_run(value)
            run.bold = bold
            run._r.get_or_add_rPr().get_or_add_rFonts().set(qn("w:eastAsia"), "Microsoft YaHei")
        data = serialize(document, abstract)
        verify_report(data, title, url, abstract, runs)
        return data
    return serialize(document, abstract)


def verify_report(data, title, url, abstract, runs):
    from docx import Document
    from docx.oxml.ns import qn
    doc = Document(io.BytesIO(data))
    tail = doc.paragraphs[-6:]
    if (len(tail) != 6 or tail[0].text != title or
            [p.text for p in tail[2:5]] != ["Abstract", abstract, "研究贡献分析"] or
            [(r.text, r.bold) for r in tail[5].runs] != runs):
        raise ValueError("document_error")
    link = tail[1]._p.find(qn("w:hyperlink"))
    if link is None or doc.part.rels[link.get(qn("r:id"))].target_ref != url:
        raise ValueError("document_error")


def replace(source, edit):
    from docx import Document
    if not source:
        raise ValueError("choose_document")
    doc = Document(source)
    hits = [(p, m) for p in doc.paragraphs for m in re.finditer(re.escape(edit.old), p.text, re.I)]
    if not hits:
        raise ValueError("text_not_found")
    if len(hits) != 1:
        raise ValueError("ambiguous_target")
    paragraph, hit = hits[0]
    before = paragraph.text
    if "".join(r.text for r in paragraph.runs) != before:
        raise ValueError("complex_text")
    offset = 0
    for run in paragraph.runs:
        n = len(run.text)
        if offset < hit.end() and offset+n > hit.start():
            if any(not child.tag.endswith(("}rPr", "}t")) for child in run._r):
                raise ValueError("complex_text")
            run.text = (run.text[:max(0, hit.start()-offset)]
                        + (edit.new if offset <= hit.start() else "")
                        + run.text[hit.end()-offset:])
        offset += n
    return serialize(doc, before[:hit.start()]+edit.new+before[hit.end():])


def serialize(document, expected):
    from docx import Document
    buf = io.BytesIO()
    document.save(buf)
    if expected not in (p.text for p in Document(buf).paragraphs):
        raise ValueError("document_error")
    return buf.getvalue()


def save(data, directory):
    folder = Path(directory)
    folder.mkdir(exist_ok=True, parents=True)
    file = folder / ("Note-" + datetime.now().strftime("%Y%m%d-%H%M%S-") + secrets.token_hex(3) + ".docx")
    with file.open("xb") as f:
        f.write(data)
    if file.read_bytes() != data:
        raise ValueError("document_error")
    return file.resolve()
