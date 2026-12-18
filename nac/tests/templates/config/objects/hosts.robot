{# iterate_list_chunked fmc.domains name domain_name objects.hosts 200 #}
*** Settings ***
Documentation    Verify Hosts
Suite Setup      Run Keywords    Login FMC    AND    Load All Hosts
Default Tags     fmc    day1    config    hosts
Resource    {{ '../' * (3 + domain_name.count('/')) }}fmc_common.resource

*** Keywords ***
Fetch All Hosts Into Store
{% for domain in fmc.domains | default([]) %}
{% if domain.objects.hosts is defined and domain.objects.hosts %}
    ${hosts}=    Get All Objects By Name    /api/fmc_config/v1/domain/${FMC_DOMAIN_MAP['{{ domain.name }}']}/object/hosts?
    ${hosts_json}=    Evaluate    json.dumps($hosts)    modules=json
    Set Parallel Value For Key    hosts_{{ domain.name }}    ${hosts_json}
{% if domain.name == domain_name %}
    Set Suite Variable    ${HOSTS_{{ domain.name }}}    ${hosts}
    Set Suite Variable    ${HOSTS_FETCHED}    ${True}
{% endif %}
{% endif %}
{% endfor %}

Load All Hosts
    Set Suite Variable    ${HOSTS_FETCHED}    ${False}
    Run Only Once    Fetch All Hosts Into Store
{% for domain in fmc.domains | default([]) %}
{% if domain.name == domain_name %}
    IF    not $HOSTS_FETCHED
        ${hosts_json}=    Get Parallel Value For Key    hosts_{{ domain.name }}
        ${HOSTS_{{ domain.name }}}=    Evaluate    json.loads($hosts_json)    modules=json
        Set Suite Variable    ${HOSTS_{{ domain.name }}}
    END
{% endif %}
{% endfor %}

*** Test Cases ***
{% for domain in fmc.domains | default([]) %}
{% if domain.name == domain_name %}
{% for host in domain.objects.hosts | default([]) %}

Verify Host - {{ domain.name }}:{{ host.name }}
    IF    '{{ host.name }}' not in ${HOSTS_{{ domain.name }}}    Fail    Item not found on FMC
    ${HOST}=    Set Variable    ${HOSTS_{{ domain.name }}}[{{ host.name }}]

    Should Be Equal Value JMESPath String    ${HOST}   name              {{ host.name }}
    Should Be Equal                          ${HOST['value'].lower()}    {{ host.ip | lower }}

    {% if host.description is defined or defaults.fmc.domains.objects.hosts.description is defined %}
    Should Be Equal Value JMESPath String    ${HOST}   description       {{ host.description | default(defaults.fmc.domains.objects.hosts.description) }}
    {% endif %}

    {% if host.overridable is defined or defaults.fmc.domains.objects.hosts.overridable is defined or host.overrides is defined %}
    {% if host.overrides is defined %}
    Should Be Equal Value JMESPath String    ${HOST}   overridable      True
    {% else %}
    Should Be Equal Value JMESPath String    ${HOST}   overridable      {{ host.overridable | default(defaults.fmc.domains.objects.hosts.overridable) }}
    {% endif %}
    {% endif %}

{% endfor %}
{% endif %}
{% endfor %}
