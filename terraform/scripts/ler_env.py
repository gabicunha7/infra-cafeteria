"""Devolve uma variavel de ambiente para o data "external" do Terraform.

Entrada (stdin): {"nome": "BACK_DB_PASSWORD"}
Saida (stdout):  {"valor": "<conteudo da variavel ou vazio>"}
"""
import json
import os
import sys

nome = json.load(sys.stdin)["nome"]
json.dump({"valor": os.environ.get(nome, "")}, sys.stdout)
