using System.ComponentModel.DataAnnotations;

namespace FarmaciaSolidariaCristiana.Models
{
    public class Medicine
    {
        public int Id { get; set; }

        [Required(ErrorMessage = "El nombre es obligatorio")]
        [StringLength(200, ErrorMessage = "El nombre no puede exceder 200 caracteres")]
        [Display(Name = "Nombre del Medicamento")]
        public string Name { get; set; } = string.Empty;

        [Display(Name = "Descripción")]
        [StringLength(1000, ErrorMessage = "La descripción no puede exceder 1000 caracteres")]
        public string? Description { get; set; }

        [Display(Name = "Cantidad en Stock")]
        [Range(0, int.MaxValue, ErrorMessage = "La cantidad debe ser mayor o igual a 0")]
        public int StockQuantity { get; set; } = 0;

        [Display(Name = "Unidad")]
        [StringLength(50, ErrorMessage = "La unidad no puede exceder 50 caracteres")]
        public string Unit { get; set; } = "comprimidos";

        [Display(Name = "Código Nacional (CN)")]
        [StringLength(50, ErrorMessage = "El código nacional no puede exceder 50 caracteres")]
        public string? NationalCode { get; set; }

        // Navigation properties
        public ICollection<Delivery>? Deliveries { get; set; }
        public ICollection<Donation>? Donations { get; set; }
    }
}
