using System.ComponentModel.DataAnnotations;

namespace FarmaciaSolidariaCristiana.Models
{
    public class Supply
    {
        public int Id { get; set; }

        [Required(ErrorMessage = "El nombre del insumo es obligatorio")]
        [StringLength(200, ErrorMessage = "El nombre no puede exceder 200 caracteres")]
        [Display(Name = "Nombre del Insumo")]
        public string Name { get; set; } = string.Empty;

        [Display(Name = "Descripción")]
        [StringLength(1000, ErrorMessage = "La descripción no puede exceder 1000 caracteres")]
        public string? Description { get; set; }

        [Required(ErrorMessage = "La cantidad en stock es obligatoria")]
        [Range(0, int.MaxValue, ErrorMessage = "La cantidad debe ser mayor o igual a 0")]
        [Display(Name = "Cantidad en Stock")]
        public int StockQuantity { get; set; }

        [Display(Name = "Unidad")]
        [StringLength(50, ErrorMessage = "La unidad no puede exceder 50 caracteres")]
        public string Unit { get; set; } = "Unidades";
    }
}
