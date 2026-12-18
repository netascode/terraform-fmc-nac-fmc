from nac_validate import RuleBase, Violation


class Rule(RuleBase):
    id = "304"
    description = "Verify site-to-site VPN endpoints match the network topology"
    severity = "HIGH"

    title = "SITE-TO-SITE VPN ENDPOINTS DON'T MATCH THE TOPOLOGY"
    affected_items_label = "Site-to-site VPNs"
    explanation = """\
The endpoints of a site-to-site VPN depend on its network_topology: a
POINT_TO_POINT VPN has exactly two endpoints, both with peer_type PEER, and a
HUB_AND_SPOKE VPN needs at least one HUB and one SPOKE endpoint. FMC rejects
other combinations. Endpoint names must be unique within a VPN, which the
schema checks."""
    recommendation = """\
Give the VPN the endpoints its topology requires:

  fmc:
    domains:
      - name: Global
        vpns:
          site_to_site:
            - name: S2S_HUB
              network_topology: HUB_AND_SPOKE
              route_based: false
              endpoints:
                - name: FTD_HUB
                  peer_type: HUB
                  extranet_device: false
                - name: FTD_SPOKE1
                  peer_type: SPOKE
                  extranet_device: false"""

    @classmethod
    def match(cls, inventory):
        violations = []
        for domain in ((inventory.get("fmc") or {}).get("domains")) or []:
            domain_name = domain.get("name")
            for vpn in ((domain.get("vpns") or {}).get("site_to_site")) or []:
                vpn_name = vpn.get("name")
                path = f"fmc.domains[name={domain_name}].vpns.site_to_site[name={vpn_name}]"
                endpoints = vpn.get("endpoints") or []
                topology = vpn.get("network_topology")

                def violation(message, endpoint_path=None, **details):
                    violations.append(
                        Violation(
                            message=message,
                            path=f"{path}.endpoints{endpoint_path or ''}",
                            details={"domain": domain_name, "vpn": vpn_name, "network_topology": topology, **details},
                        )
                    )

                if topology == "POINT_TO_POINT":
                    if len(endpoints) != 2:
                        violation(
                            f"POINT_TO_POINT VPN has {len(endpoints)} endpoints, it needs exactly 2",
                            endpoints=len(endpoints),
                        )
                    for endpoint in endpoints:
                        if endpoint.get("peer_type") != "PEER":
                            violation(
                                f"POINT_TO_POINT endpoint {endpoint.get('name')} has peer_type "
                                f"{endpoint.get('peer_type')}, it must be PEER",
                                f"[name={endpoint.get('name')}].peer_type",
                                endpoint=endpoint.get("name"),
                            )
                elif topology == "HUB_AND_SPOKE":
                    peer_types = {endpoint.get("peer_type") for endpoint in endpoints}
                    for peer_type in ("HUB", "SPOKE"):
                        if peer_type not in peer_types:
                            violation(
                                f"HUB_AND_SPOKE VPN has no {peer_type} endpoint",
                                missing_peer_type=peer_type,
                            )
        return violations
