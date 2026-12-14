package main

import (
	"bytes"
	"encoding/json"
	"strings"
	"sync"
)

// One service drives one module, but HiDeck can manage several. Everything the
// App lists, reads or sends through this service is limited to the configured
// device, so two services on one HiDeck never mix their calls or messages.
func configuredDevice() string { return envOrDefault("VOICE_WEB_DEVICE_ID", "eth1") }

// SIM card -> HiDeck device, learned while that device was online. A module
// that restarts briefly reports no device for its SIM; this keeps its
// messages out of the other service meanwhile.
var smsSIMOwners sync.Map

// smsVisible hides contacts of another HiDeck device. A contact whose SIM sits
// in no device and was never seen elsewhere (history of an old card) stays
// visible, as it was before HiDeck managed a second module.
func smsVisible(deviceID, iccid string) bool {
	deviceID = strings.TrimSpace(deviceID)
	iccid = strings.TrimRight(strings.Trim(strings.TrimSpace(iccid), `"`), "Ff")
	if deviceID != "" {
		if iccid != "" {
			smsSIMOwners.Store(iccid, deviceID)
		}
		return deviceID == configuredDevice()
	}
	if iccid != "" {
		if owner, ok := smsSIMOwners.Load(iccid); ok {
			return owner.(string) == configuredDevice()
		}
	}
	return true
}

func marshalUnescaped(value any) ([]byte, error) {
	var b bytes.Buffer
	encoder := json.NewEncoder(&b)
	encoder.SetEscapeHTML(false)
	if err := encoder.Encode(value); err != nil {
		return nil, err
	}
	return bytes.TrimRight(b.Bytes(), "\n"), nil
}

// scopeDeviceList keeps only the configured device in HiDeck's device list.
func scopeDeviceList(payload []byte) ([]byte, error) {
	var document map[string]json.RawMessage
	if err := json.Unmarshal(payload, &document); err != nil {
		return nil, err
	}
	var devices []map[string]json.RawMessage
	if err := json.Unmarshal(document["devices"], &devices); err != nil {
		return nil, err
	}
	kept := make([]map[string]json.RawMessage, 0, 1)
	for _, device := range devices {
		var id string
		if json.Unmarshal(device["id"], &id) == nil && id == configuredDevice() {
			kept = append(kept, device)
		}
	}
	list, err := marshalUnescaped(kept)
	if err != nil {
		return nil, err
	}
	document["devices"] = list
	return marshalUnescaped(document)
}

// scopeSMSContacts drops contacts that belong to another HiDeck device.
func scopeSMSContacts(payload []byte) ([]byte, error) {
	var contacts []map[string]json.RawMessage
	if err := json.Unmarshal(payload, &contacts); err != nil {
		return nil, err
	}
	kept := make([]map[string]json.RawMessage, 0, len(contacts))
	for _, contact := range contacts {
		var deviceID, iccid string
		json.Unmarshal(contact["device_id"], &deviceID)
		json.Unmarshal(contact["iccid"], &iccid)
		if smsVisible(deviceID, iccid) {
			kept = append(kept, contact)
		}
	}
	return marshalUnescaped(kept)
}
