"""Prepara a rede e os scripts de instalação das máquinas micro (16/12/2026).

- Libera a porta 8080 só para a rede interna (a micro-n8n chega na Evolution API da micro-whatsapp).
- Envia instalar_n8n.sh e instalar_whatsapp.sh para o bucket privado "robo-config".
- Mostra no resumo os IPs internos e a faixa da rede, usados na instalação pelo Cloud Shell.
Não cria máquina nem nada pago. Credenciais só nos segredos do repositório.
"""
import os

import oci


def so_pem(texto):
    linhas = texto.replace("\r", "").strip().splitlines()
    ini = next(i for i, l in enumerate(linhas) if l.startswith("-----BEGIN"))
    fim = next(i for i, l in enumerate(linhas) if l.startswith("-----END"))
    return "\n".join(linhas[ini:fim + 1]) + "\n"


def resumo(texto):
    print(texto)
    arq = os.environ.get("GITHUB_STEP_SUMMARY")
    if arq:
        with open(arq, "a") as f:
            f.write(texto + "\n\n")


cfg = {
    "user": os.environ["OCI_USER"].strip(),
    "fingerprint": os.environ["OCI_FINGERPRINT"].strip(),
    "tenancy": os.environ["OCI_TENANCY"].strip(),
    "region": os.environ.get("OCI_REGION", "sa-saopaulo-1").strip(),
    "key_content": so_pem(os.environ["OCI_KEY"]),
}
oci.config.validate_config(cfg)
T = cfg["tenancy"]
compute = oci.core.ComputeClient(cfg)
rede = oci.core.VirtualNetworkClient(cfg)
armazenamento = oci.object_storage.ObjectStorageClient(cfg)

vcn = rede.list_vcns(T, display_name="rede-consultorio").data[0]
faixa = vcn.cidr_block
subrede = rede.list_subnets(T, vcn_id=vcn.id, display_name="subrede-publica").data[0]
resumo(f"- Rede interna: **{faixa}**")

for sl_id in subrede.security_list_ids:
    sl = rede.get_security_list(sl_id).data
    portas = sorted({(r.tcp_options.destination_port_range.min if r.tcp_options and r.tcp_options.destination_port_range else 0)
                     for r in sl.ingress_security_rules if r.protocol == "6"})
    resumo(f"- Lista de segurança {sl.display_name}: portas TCP de entrada {portas}")
    ja = any(r.protocol == "6" and r.source == faixa and r.tcp_options and r.tcp_options.destination_port_range
             and r.tcp_options.destination_port_range.min == 8080 for r in sl.ingress_security_rules)
    if not ja:
        regra = oci.core.models.IngressSecurityRule(
            protocol="6", source=faixa, source_type="CIDR_BLOCK", is_stateless=False,
            description="Evolution API: so a rede interna (micro-n8n)",
            tcp_options=oci.core.models.TcpOptions(destination_port_range=oci.core.models.PortRange(min=8080, max=8080)))
        rede.update_security_list(sl_id, oci.core.models.UpdateSecurityListDetails(
            ingress_security_rules=sl.ingress_security_rules + [regra]))
        resumo(f"- Porta 8080 liberada só para {faixa} em {sl.display_name}")
    else:
        resumo(f"- Porta 8080 já estava liberada só para {faixa}")

ns = armazenamento.get_namespace().data
for nome in ["instalar_n8n.sh", "instalar_whatsapp.sh"]:
    with open(nome, "rb") as f:
        armazenamento.put_object(ns, "robo-config", nome, f.read())
    resumo(f"- {nome} enviado ao bucket robo-config")

for nome in ["micro-n8n", "micro-whatsapp"]:
    inst = [i for i in compute.list_instances(T, display_name=nome).data if i.lifecycle_state == "RUNNING"][0]
    for va in compute.list_vnic_attachments(T, instance_id=inst.id).data:
        v = rede.get_vnic(va.vnic_id).data
        resumo(f"- **{nome}**: IP interno **{v.private_ip}**, IP público {v.public_ip}")
