"""Extrator da ANS (extracao/ans_icb.py): regras puras e leitura da landing."""
import hashlib
import json

import pytest

import ans_icb

CABECALHO = ";".join(ans_icb.COLUNAS_ICB)
BASE = "/Volumes/saude_dev/landing/ans/icb/competencia=202609/uf=AL"


# ------------------------------------------------------------------ nomes e caminhos

def test_nome_e_url_do_zip_seguem_o_padrao_da_ans():
    assert ans_icb.nome_zip("202609", "AL") == "pda-024-icb-AL-2026_09.zip"
    assert ans_icb.url_zip("202609", "AL") == f"{ans_icb.URL_ICB}/202609/pda-024-icb-AL-2026_09.zip"


def test_pasta_base_particiona_por_competencia_e_uf():
    assert ans_icb.pasta_base("saude_dev", "202609", "AL") == BASE


def test_sha256_igual_ao_hashlib(tmp_path):
    arq = tmp_path / "x.bin"
    arq.write_bytes(b"a" * (3 * 1024 * 1024 + 7))      # mais de um bloco de leitura
    assert ans_icb.sha256(arq) == hashlib.sha256(arq.read_bytes()).hexdigest()


# ------------------------------------------------------------------ validação do CSV

def _csv(tmp_path, texto, encoding="utf-8"):
    arq = tmp_path / "icb.csv"
    arq.write_text(texto, encoding=encoding)
    return arq


def test_csv_valido_conta_so_as_linhas_de_dados(tmp_path):
    arq = _csv(tmp_path, CABECALHO + "\r\nl1\r\nl2\r\nl3\r\n")
    assert ans_icb.validar_csv(arq, "202609/AL") == 3


def test_csv_com_bom_do_excel_e_aceito(tmp_path):
    arq = _csv(tmp_path, CABECALHO + "\nl1\n", encoding="utf-8-sig")
    assert ans_icb.validar_csv(arq, "202609/AL") == 1


@pytest.mark.parametrize("cabecalho", [
    CABECALHO.replace("CD_OPERADORA", "CD_OPERADORA_ANS"),            # coluna renomeada
    ";".join(ans_icb.COLUNAS_ICB[:-1]),                               # coluna a menos
    ";".join(ans_icb.COLUNAS_ICB + ["NOVA"]),                         # coluna a mais
    ",".join(ans_icb.COLUNAS_ICB),                                    # separador trocado
])
def test_layout_diferente_derruba_antes_do_upload(tmp_path, cabecalho):
    arq = _csv(tmp_path, cabecalho + "\nl1\n")
    with pytest.raises(SystemExit, match="cabeçalho diferente"):
        ans_icb.validar_csv(arq, "202609/AL")


def test_csv_sem_dados_derruba(tmp_path):
    arq = _csv(tmp_path, CABECALHO + "\n")
    with pytest.raises(SystemExit, match="sem linhas de dados"):
        ans_icb.validar_csv(arq, "202609/AL")


# ------------------------------------------------------------------ versões na landing

def test_sem_pasta_na_landing_nao_ha_versao(workspace):
    assert ans_icb.versoes_completas(workspace(), BASE) == []


def test_so_versao_com_manifesto_conta(workspace):
    w = workspace({
        f"{BASE}/versao=1/x.csv": b"", f"{BASE}/versao=1/manifesto.json": b"{}",
        f"{BASE}/versao=2/x.csv": b"",                                   # carga interrompida
        f"{BASE}/versao=10/x.csv": b"", f"{BASE}/versao=10/manifesto.json": b"{}",
        f"{BASE}/rascunho/manifesto.json": b"{}",                        # fora do padrão
        f"{BASE}/versao=3": b"",                                         # arquivo, não pasta
    })
    assert ans_icb.versoes_completas(w, BASE) == [1, 10]                 # ordem numérica


def test_manifesto_legado_com_underscore_nao_e_reconhecido(workspace):
    w = workspace({f"{BASE}/versao=1/_manifest.json": b"{}"})
    assert ans_icb.versoes_completas(w, BASE) == []


def test_ler_manifesto(workspace):
    m = {"linhas": 42, "sha256_zip": "abc"}
    w = workspace({f"{BASE}/versao=1/manifesto.json": json.dumps(m).encode()})
    assert ans_icb.ler_manifesto(w, f"{BASE}/versao=1") == m
    with pytest.raises(SystemExit, match="sem manifesto"):
        ans_icb.ler_manifesto(w, f"{BASE}/versao=2")


# ------------------------------------------------------------------ laço da carga

def test_carregar_nao_duplica_o_que_ja_tem_versao(workspace, monkeypatch):
    w = workspace({f"{BASE}/versao=1/manifesto.json": b"{}"})
    chamadas = []
    monkeypatch.setattr(ans_icb, "carregar_versao",
                        lambda w, cat, comp, uf, versao, **kw: chamadas.append((comp, uf, versao)) or {"linhas": 5})
    a = type("Args", (), {"modo": "carregar", "catalogo": "saude_dev"})()
    gravadas, contadores, relatorio = [], [0, 0, 0], []

    ans_icb.processar(w, a, ["202609"], ["AL", "PE"], relatorio, gravadas, contadores)

    assert chamadas == [("202609", "PE", 1)]          # AL já tinha versão
    assert contadores == [1, 0, 1]
    assert gravadas == [{"competencia": "202609", "uf": "PE", "acao": "carregada", "versao": 1, "linhas": 5}]
