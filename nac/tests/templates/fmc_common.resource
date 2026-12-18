*** Settings ***
Library    pabot.PabotLib
Library    RequestsLibrary
Library    JMESPathLibrary
Library    Collections
Library    OperatingSystem
Library    String
Library    Process

*** Variables ***
${FMC_MAX_CONN}        ${10}      # FMC concurrent-connection limit
${FMC_SEM_POLL}        ${0.05}    # semaphore poll interval (s)
${FMC_RATE_FALLBACK}   ${0.5}     # fallback slot spacing = 120 req/min

*** Keywords ***
Get FMC Token
    ${auth}=    Create List    %{FMC_USERNAME}    %{FMC_PASSWORD}
    ${verify}=    Get Parallel Value For Key    fmc_verify
    ${log_level}=   Set Log Level   NONE
    Create Session    fmc_login    %{FMC_URL}   auth=${auth}  verify=${verify}    disable_warnings=1    backoff_factor=1    retry_status_list=[429]
    Set Log Level   ${log_level}
    ${response}=    Wait Until Keyword Succeeds    5x    10s    POST On Session    fmc_login    /api/fmc_platform/v1/auth/generatetoken
    ${fmc_domain_map}=    Evaluate    {d['name']: d['uuid'] for d in json.loads($response.headers['DOMAINS'])}    modules=json

    Set Parallel Value For Key    fmc_token    ${response.headers['X-auth-access-token']}
    Set Parallel Value For Key    fmc_domain_map    ${fmc_domain_map}

Setup cdFMC Session
    ${verify}=    Get Parallel Value For Key    fmc_verify
    ${log_level}=   Set Log Level   NONE
    ${fmc_token}=    Get Parallel Value For Key    fmc_token
    Create Session    cdfmc_login    %{FMC_URL}   headers={"content-type": "application/json", "Authorization": "Bearer ${fmc_token}"}  verify=${verify}    disable_warnings=1    backoff_factor=1    retry_status_list=[429]
    Set Log Level   ${log_level}
    ${response}=   Wait Until Keyword Succeeds    5x    10s    GET On Session    cdfmc_login    /api/fmc_platform/v1/info/domain
    ${fmc_domain_map}=    Evaluate    {d['name']: d['uuid'] for d in $response.json()['items']}

    Set Parallel Value For Key    fmc_domain_map    ${fmc_domain_map}

Login FMC
    ${fmc_username}=    Get Environment Variable    FMC_USERNAME    default=${EMPTY}
    ${fmc_password}=    Get Environment Variable    FMC_PASSWORD    default=${EMPTY}
    ${fmc_token}=     Get Environment Variable    FMC_TOKEN    default=${EMPTY}
    ${fmc_insecure}=    Get Environment Variable    FMC_INSECURE    True
    ${verify}=    Evaluate    "${fmc_insecure}".lower() != "true"
    Set Parallel Value For Key    fmc_verify    ${verify}

    IF   "${fmc_username}" != "${EMPTY}" and "${fmc_password}" != "${EMPTY}"
        Run Only Once    Get FMC Token
        ${fmc_token}=    Get Parallel Value For Key    fmc_token
        Create Session    fmc    %{FMC_URL}    headers={"content-type": "application/json", "X-auth-access-token":"${fmc_token}"}    verify=${verify}    disable_warnings=1    backoff_factor=1    retry_status_list=[429]
    ELSE IF   "${fmc_token}" != "${EMPTY}"
        Set Parallel Value For Key    fmc_token    ${fmc_token}
        ${fmc_url}=    Get Environment Variable    FMC_URL
        ${scc_match}=    Evaluate    bool(re.match(r'^https://api\\.\\S+?\\.security\\.cisco\\.com/firewall$$', $fmc_url))    modules=re
        IF    ${scc_match}
            ${fmc_url}=    Set Variable    ${fmc_url}/v1/cdfmc
            Set Environment Variable    FMC_URL    ${fmc_url}
        END
        Run Only Once    Setup cdFMC Session
        Create Session    fmc    %{FMC_URL}    headers={"content-type": "application/json", "Authorization": "Bearer ${fmc_token}"}    verify=${verify}    disable_warnings=1    backoff_factor=1    retry_status_list=[429]
    ELSE
        Fatal Error    No credentials provided for FMC. Please set either FMC_USERNAME and FMC_PASSWORD or FMC_TOKEN environment variables.
    END

    Run Only Once    Init FMC Throttling

    ${fmc_domain_map}=    Get Parallel Value For Key    fmc_domain_map
    Set Global Variable    ${FMC_DOMAIN_MAP}    ${fmc_domain_map}

Should Be Equal Value JMESPath String
    [Arguments]    ${json}    ${json_path}   ${value}=${EMPTY}
    IF   "${value}" == "${EMPTY}"    RETURN
    ${r_value}=   JSON Search   ${json}   ${json_path}
    Should Be Equal As Strings   ${r_value}   ${value}

Should Be Equal Value JMESPath String Case Insensitive
    [Arguments]    ${json}    ${json_path}   ${value}=${EMPTY}
    IF   "${value}" == "${EMPTY}"    RETURN
    ${r_value}=   JSON Search   ${json}   ${json_path}
    ${tmp_val}=   Convert To Lowercase   ${r_value}
    Should Be Equal As Strings     ${tmp_val}   ${value.lower()}

Should Be Equal Value JMESPath List
    [Arguments]    ${json}    ${json_path}   ${value}=${None}
    IF   "${value}" == "${None}"    RETURN
    ${r_value}=   JSON Search   ${json}   ${json_path}
    Lists Should Be Equal   ${r_value}   ${value}   ignore_order=True

Should Be Equal Value JMESPath List Of Dictionaries
    #
    #Data model: literals: ["obj1", "obj2"]
    #FMC:        literals: [{"name": "obj1"},{"name": "obj2"}]
    #}
    [Arguments]    ${json}    ${json_path}    ${key}    ${value}=${None}
    IF   "${value}" == "${None}"    RETURN
    ${r_value}=    JSON Search    ${json}    ${json_path}
    ${r_value_extracted}=    Evaluate    [e["${key}"] for e in $r_value]
    ${l_value}=    Evaluate    ${value}
    Lists Should Be Equal    ${r_value_extracted}    ${l_value}    ignore_order=True

Should Value be in Json List Of Dictionaries
    [Arguments]    ${json}    ${key}    ${value}=${None}
    IF   "${value}" == "${None}"    Fail    Device not present in the configuration
    ${r_value_extracted}=    Evaluate    [e["${key}"] for e in $json]
    IF    $value not in $r_value_extracted    Fail    Device not on the list of target devices for checked policy

Get All Objects
    [Arguments]    ${url}
    ${r}=    FMC GET    fmc    url=${url}expanded=true&limit=1000
    ${json}=    Set Variable    ${r.json()}
    IF     'items' not in ${json}
        @{objects}      Create List
    ELSE
        @{objects}      Create List    @{json['items']}
    END

    WHILE    'paging' in ${json} and 'next' in ${json['paging']}
        ${r}=       FMC GET    fmc    url=${json['paging']['next'][0]}
        ${json}=    Set Variable    ${r.json()}
        Append To List    ${objects}       @{json['items']}
    END

    RETURN    ${objects}

Get All Objects By Name
    [Arguments]    ${url}     ${key}=${None}
    ${objects}=    Get All Objects    ${url}
    ${objects_by_name}=    Create Dictionary
    FOR    ${element}    IN    @{objects}
        IF    "${key}" == "${None}"
            Set To Dictionary    ${objects_by_name}    ${element['name']}    ${element}
        ELSE
            Set To Dictionary    ${objects_by_name}    ${element['${key}']}     ${element}
        END
    END

    RETURN    ${objects_by_name}

Dictionaries of Lists and String Should Be Equal
    [Arguments]    ${obj1}     ${obj2}

    ${dict1}    Evaluate    ast.literal_eval($obj1)    modules=ast
    ${dict2}    Evaluate    ast.literal_eval($obj2)    modules=ast

    ${keys1}     Get Dictionary Keys     ${dict1}
    ${keys2}     Get Dictionary Keys     ${dict2}
    Lists Should Be Equal    ${keys1}    ${keys2}    ignore_order=${True}

    FOR    ${key}     IN     @{keys1}
        IF    "${key}" in ["objects", "literals"]
            Lists Should Be Equal    ${dict1['${key}']}      ${dict2['${key}']}     ignore_order=${True}
        ELSE IF    "${key}" == "action"
            Should Be Equal As Strings    ${dict1['${key}']}      ${dict2['${key}']}
        END
    END

Init FMC Throttling
    # Run Only Once per pabot run. Detects the FMC version to pick the request
    # rate cap (>=7.4.1 -> 300/min, else 120/min) and initialises the shared
    # rate-limiter + concurrency-semaphore state. Falls back to 120/min on any
    # detection failure.
    ${interval}=    Set Variable    ${FMC_RATE_FALLBACK}
    TRY
        ${r}=          GET On Session    fmc    url=/api/fmc_platform/v1/info/serverversion
        ${version}=    JSON Search    ${r.json()}    items[0].serverVersion
        ${parts}=      Evaluate    tuple(int(n) for n in (re.findall('[0-9]+', $version) + ['0','0','0'])[:3])    modules=re
        ${is_high}=    Evaluate    ${parts} >= (7, 4, 1)
        ${interval}=   Set Variable If    ${is_high}    ${0.2}    ${0.5}
        Log    FMC version ${version} -> ${interval}s request spacing    console=True
    EXCEPT    AS    ${err}
        Log    FMC version detection failed (${err}); falling back to 120 req/min    level=WARN    console=True
    END
    Set Parallel Value For Key    rl_min_interval    ${interval}
    ${now}=    Evaluate    time.time()    modules=time
    Set Parallel Value For Key    rl_next_slot       ${now}
    Set Parallel Value For Key    conn_in_use        ${0}

Throttle FMC
    # Global metronome: reserve the next evenly-spaced request slot under a lock,
    # then sleep until it. The lock is released before sleeping so workers fan out
    # across slots instead of stampeding.
    Acquire Lock    fmc_throttle
    ${now}=         Evaluate    time.time()    modules=time
    ${next}=        Get Parallel Value For Key    rl_next_slot
    ${interval}=    Get Parallel Value For Key    rl_min_interval
    ${slot}=        Evaluate    max(${now}, ${next})
    ${new}=         Evaluate    ${slot} + ${interval}
    Set Parallel Value For Key    rl_next_slot    ${new}
    Release Lock    fmc_throttle
    ${sleep}=       Evaluate    max(0, ${slot} - ${now})
    Sleep    ${sleep}

Acquire FMC Slot
    # Counting semaphore: block until fewer than ${FMC_MAX_CONN} requests are in flight.
    WHILE    True    limit=NONE
        Acquire Lock    fmc_conn_sem
        ${in_use}=    Get Parallel Value For Key    conn_in_use
        IF    ${in_use} < ${FMC_MAX_CONN}
            ${next_in_use}=    Evaluate    ${in_use} + 1
            Set Parallel Value For Key    conn_in_use    ${next_in_use}
            Release Lock    fmc_conn_sem
            RETURN
        END
        Release Lock    fmc_conn_sem
        Sleep    ${FMC_SEM_POLL}
    END

Release FMC Slot
    Acquire Lock    fmc_conn_sem
    ${in_use}=    Get Parallel Value For Key    conn_in_use
    ${new}=       Evaluate    max(0, ${in_use} - 1)
    Set Parallel Value For Key    conn_in_use    ${new}
    Release Lock    fmc_conn_sem

FMC GET
    # Throttled, concurrency-capped wrapper around GET On Session. The slot is
    # released in FINALLY so a failed/timed-out request can never leak it.
    [Arguments]    ${session}    @{args}    &{kwargs}
    Throttle FMC
    Acquire FMC Slot
    TRY
        ${r}=    GET On Session    ${session}    @{args}    &{kwargs}
    FINALLY
        Release FMC Slot
    END
    RETURN    ${r}
