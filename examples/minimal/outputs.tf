output "ns_records" {
  description = "Name servers to set at the registrar for the domain."
  value       = module.dns.ns_records[var.domain_name]
}

output "ds_record" {
  description = "DS record to publish at the registrar once the name servers have propagated."
  value       = module.dns.ds_records[var.domain_name]
}

output "camosur" {
  description = "camosur module outputs."
  value       = module.camosur
}
