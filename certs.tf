resource "local_sensitive_file" "device_cert" {
  content  = aws_iot_certificate.esp32.certificate_pem
  filename = "${path.module}/certs/device.crt"
}

resource "local_sensitive_file" "device_key" {
  content  = aws_iot_certificate.esp32.private_key
  filename = "${path.module}/certs/device.key"
}


